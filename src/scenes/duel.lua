-- The duel screen: board, hover info, log, action bar, and every modal that can appear.
-- Built from widgets (src/ui/widgets): a BoardView for the field, Panels/Labels/CardView for the side panels,
-- Buttons for the action bar, Dialogs (via src/ui/modals.lua) for every question, PopupMenu for card actions.
local bit = require("bit")
local C = require("src.engine.constants")
local P = require("src.engine.protocol")
local db = require("src.engine.db")
local text = require("src.engine.text")
local Board = require("src.ui.board")
local Prompt = require("src.ui.prompt")
local Modals = require("src.ui.modals")
local UI = require("src.ui.ui")
local K = require("src.engine.luaconstants")
local Panel = require("src.ui.widgets.panel")
local Label = require("src.ui.widgets.label")
local Button = require("src.ui.widgets.button")
local CardView = require("src.ui.widgets.cardview")
local BoardView = require("src.ui.widgets.boardview")

local DuelScene = {}
DuelScene.__index = DuelScene

local L = C.LOCATION
local D = K.DUEL
local PANEL_X = D.PANEL_X

-- Whether the player is asked about chaining effects; kept across duels until the program exits.
local chainEnabled = true

----------------------------------------------------------------------------------------------
-- Construction
----------------------------------------------------------------------------------------------

-- Builds the screen. switch: scene switcher from main.lua; session: any object implementing the Session interface
-- (see src/game/session.lua): a local hotseat session, a hosted duel or a client view of a remote duel.
function DuelScene.new(switch, session)
    local self = setmetatable({}, DuelScene)
    self.switch = switch
    self.board = Board.new()
    self.session = session
    chainEnabled = true -- every duel starts with chain prompts on (an earlier duel's "Chain: Off" must not carry over)
    self.viewer = session.localPlayer or 0
    self.hotseatCurtain = session.localPlayer == nil
    self.barButtons = {}
    self.shownLog = -1
    self.shownInfo = false

    self:buildScreen()
    self:refreshPrompt()
    return self
end

-- Creates every widget that exists for the whole duel: field background, board, side panels, action bar.
function DuelScene:buildScreen()
    local stage = UI.newStage("duel", K.COLOR.BACKGROUND)
    self.stage = stage

    local F = D.FIELD_BG
    Panel.new({ parent = stage, x = F.X, y = F.Y, w = F.W, h = F.H, fill = K.COLOR.DUEL_FIELD, radius = F.RADIUS, z = 0 })
    self.boardView = BoardView.new({
        parent = stage, board = self.board, z = 1,
        -- Board context for the BoardView widget (see DuelScene:boardContext).
        getContext = function() return self:boardContext() end,
        -- A press on the board: forwarded to DuelScene:onBoardPress. hit: what was hit; x, y: stage pixels; button: mouse button.
        onPress = function(hit, x, y, button) self:onBoardPress(hit, x, y, button) end,
    })

    -- life points and turn info (left column)
    local S = D.LP
    self.lpLabels = {}
    for _, entry in ipairs({ { key = "top", y = S.TOP_Y }, { key = "bottom", y = S.BOTTOM_Y } }) do
        self.lpLabels[entry.key] = {
            name = Label.new({ parent = stage, x = S.X, y = entry.y, w = D.TURN.W, size = S.NAME_FONT,
                color = K.COLOR.TEXT_DIM, z = 2 }),
            value = Label.new({ parent = stage, x = S.X, y = entry.y + S.VALUE_DY, w = D.TURN.W, size = S.VALUE_FONT,
                color = K.COLOR.LP_VALUE, z = 2 }),
        }
    end
    local T = D.TURN
    self.turnLabels = {}
    for i = 0, 2 do
        self.turnLabels[i + 1] = Label.new({ parent = stage, x = T.X, y = T.Y + T.LINE * i, w = T.W, size = T.FONT,
            color = K.COLOR.TEXT_BLURB, z = 2 })
    end
    local CB = D.CHAIN_BUTTON
    self.chainButton = Button.new({
        parent = stage, x = CB.X, y = CB.Y, w = CB.W, h = CB.H, size = CB.FONT, label = "", z = 2,
        -- Chain button: turns the 'ask me about chains' setting on or off.
        onClick = function() self:toggleChainMode() end,
    })
    self:refreshChainButton()

    -- chain list (right of the field)
    local CH = D.CHAIN
    self.chainHeading = Label.new({ parent = stage, x = CH.X, y = CH.Y, w = CH.W, size = CH.FONT,
        color = K.COLOR.CHAIN_HEADING, text = "Chain", z = 2 })
    self.chainHeading:setVisible(false)
    self.chainLines = {}

    -- card info panel (top right)
    local I = D.INFO
    self.infoPanel = Panel.standard({ parent = stage, x = PANEL_X, y = I.Y, w = I.W, h = I.H, alpha = I.ALPHA, z = 2 })
    self.infoHint = Label.new({ parent = self.infoPanel, x = I.PAD, y = I.PLACEHOLDER_Y, w = I.W - I.PAD * 2,
        text = "Hover a card to see its details", size = I.PLACEHOLDER_FONT, color = K.COLOR.TEXT_FAINT,
        align = "center", z = 3 })
    self.infoCard = CardView.new({ parent = self.infoPanel, x = I.CARD_DX - I.CARD_W / 2, y = I.CARD_CY - I.CARD_H / 2,
        w = I.CARD_W, h = I.CARD_H, z = 3 })
    self.infoName = Label.new({ parent = self.infoPanel, x = I.TEXT_DX, y = I.NAME_Y, w = I.TEXT_W, h = I.STATS_Y - I.NAME_Y,
        size = I.NAME_FONT, color = K.COLOR.INFO_NAME, wrap = true, clip = true, z = 3 })
    self.infoStats = Label.new({ parent = self.infoPanel, x = I.TEXT_DX, y = I.STATS_Y, w = I.TEXT_W,
        h = I.DESC_Y - I.STATS_Y - 20, size = I.BODY_FONT, color = K.COLOR.TEXT_LIGHT, wrap = true, clip = true, z = 3 })
    self.infoDesc = Label.new({ parent = self.infoPanel, x = I.DESC_DX, y = I.DESC_Y, w = I.DESC_W,
        h = I.H - I.DESC_Y - 12, size = K.FONT.MD, color = K.COLOR.INFO_DESC, wrap = true, clip = true, z = 3 })
    self:showInfo(nil)

    -- log (bottom right)
    local LG = D.LOG
    self.logPanel = Panel.standard({ parent = stage, x = PANEL_X, y = LG.Y, w = I.W, h = LG.H, alpha = LG.ALPHA, z = 2 })
    self.logLabel = Label.new({ parent = self.logPanel, x = LG.PAD_X, y = LG.MIN_Y - LG.Y, w = LG.TEXT_W,
        h = LG.H - (LG.MIN_Y - LG.Y) - LG.PAD_BOTTOM, size = LG.FONT, color = K.COLOR.LOG_TEXT, wrap = true, clip = true,
        valign = "bottom", z = 3 })

    -- action bar (bottom)
    local B = D.BAR
    local barW = PANEL_X - B.GAP_TO_PANEL
    self.bar = Panel.new({ parent = stage, x = 0, y = B.Y, w = barW, h = B.H, fill = K.COLOR.PANEL_FILL, z = 2 })
    self.barTitle = Label.new({ parent = self.bar, x = B.MARGIN, y = B.TITLE_Y - B.Y, w = B.TITLE_W, size = B.TITLE_FONT,
        color = K.COLOR.PROMPT_TITLE, z = 3 })
    self.barNotice = Label.new({ parent = self.bar, x = B.MARGIN, y = B.NOTICE_Y - B.Y, w = B.TITLE_W, size = B.NOTICE_FONT,
        color = K.COLOR.NOTICE, z = 3 })
    self.barW = barW
end

-- Destroys the screen and the session.
function DuelScene:destroy()
    self:clearBarButtons()
    if self.prompt then self.prompt:destroy() self.prompt = nil end
    self:closeModals()
    if self.overlay then self.overlay:destroy() self.overlay = nil end
    if self.curtainWidget then self.curtainWidget:destroy() self.curtainWidget = nil end
    if self.debugPanel then self.debugPanel:destroy() self.debugPanel = nil end
    if self.stage then self.stage:destroy() self.stage = nil end
    self.session:destroy()
end

-- Closes the modals the scene itself owns (pile browser, leave question, card reveal).
function DuelScene:closeModals()
    if self.pileModal then self.pileModal:destroy() self.pileModal = nil end
    if self.leaveModal then self.leaveModal:destroy() self.leaveModal = nil end
    if self.reveal then self.reveal.modal:destroy() self.reveal = nil end
end

----------------------------------------------------------------------------------------------
-- Request handling
----------------------------------------------------------------------------------------------

-- Sends a response to the session and builds the prompt for whatever the core asks next. bytes: protocol response.
function DuelScene:respond(bytes)
    self.session:respond(bytes)
    self:refreshPrompt()
end

-- Frame update: polls the session, refreshes dynamic widgets and the active modal.
-- dt: seconds since the last frame.
function DuelScene:update(dt)
    self.session:update()
    if self.session.version ~= self.seenVersion then self:refreshPrompt() end
    local modal = self:activeModal()
    if self.prompt then self.prompt:update() end
    if modal and modal ~= (self.prompt and self.prompt.modal) then modal:update() end
    self:updateHud(modal)
    self:updateOverlays()
end

-- Turns the "ask me about chains" setting on or off. on: boolean.
function DuelScene:setChainMode(on)
    chainEnabled = on and true or false
    self:refreshChainButton()
end

-- Flips the chain setting and says so in the log.
function DuelScene:toggleChainMode()
    self:setChainMode(not chainEnabled)
    self.session:addLog(chainEnabled and "Chaining on: you will be asked to chain effects."
        or "Chaining off: optional chain windows are declined automatically.")
end

-- Updates the text of the Chain button.
function DuelScene:refreshChainButton()
    if self.chainButton then self.chainButton:setLabel(chainEnabled and "Chain: On" or "Chain: Off") end
end

-- Builds the prompt for the pending request, silently answering requests that need no input.
function DuelScene:refreshPrompt()
    local session = self.session
    if self.prompt then self.prompt:destroy() end
    self.prompt, self.unsupported = nil, nil
    if self.pileModal then self.pileModal:destroy() self.pileModal = nil end

    while session.request do
        local request = session.request
        if request.kind == "chain" and not request.forced and not chainEnabled then
            -- say what was skipped: a silent decline looks exactly like "I could not activate it"
            local names = {}
            for i, c in ipairs(request.chains) do names[i] = db.getName(c.code) or ("#" .. c.code) end
            session:addLog("(chain window skipped, Chain is Off: " .. table.concat(names, ", ") .. ")")
            session:respond(P.integer(K.RESPONSE.DECLINE))
        else
            local env = {
                snapshot = session.snapshot,
                -- Prompt environment: sends the player's answer to the core. bytes: protocol response.
                respond = function(bytes) self:respond(bytes) end,
                -- Prompt environment: switches chain asking on or off. on: boolean.
                setChainMode = function(on) self:setChainMode(on) end,
                -- Prompt environment: adds a line to the duel log. line: text.
                log = function(line) session:addLog(line) end,
            }
            local prompt, autoBytes = Prompt.create(env, request)
            if prompt then
                self.prompt = prompt
                if session.localPlayer == nil and self.viewer ~= request.player then
                    self.viewer = request.player
                    self:setCurtain(self.hotseatCurtain)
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
    self:rebuildBarButtons()
end

----------------------------------------------------------------------------------------------
-- Board
----------------------------------------------------------------------------------------------

-- What BoardView needs to paint: snapshot, viewer and the highlight callbacks of the current prompt.
function DuelScene:boardContext()
    local prompt = self.prompt
    local ctx = {
        -- Board hook: how a card should be highlighted right now. card: a board card; returns "selectable" or nil.
        cardState = function(card) return prompt and prompt:cardState(card) end,
        -- Board hook: how a zone should be highlighted. c, l, s: controller, location, sequence of the zone.
        zoneState = function(c, l, s) return prompt and prompt:zoneState(c, l, s) end,
        -- Board hook: how a pile (deck/grave/banished/extra) should be highlighted. c, l: controller and location.
        pileState = function(c, l) return prompt and prompt:pileState(c, l) end,
    }
    return self.session.snapshot, self.viewer, ctx
end

-- A mouse button went down on the board. hit: Board:hit result (card / zone / pile) or nil; x, y: stage pixels;
-- button: 1 left, 2 right.
function DuelScene:onBoardPress(hit, x, y, button)
    local session, prompt = self.session, self.prompt
    if self.curtain or session.finished or session.disconnected or self:activeModal() then return end
    if not hit then return end
    if button == 1 and prompt then
        if hit.card and prompt:clickCard(hit.card, x, y) then return end
        if hit.zone and prompt:clickZone(hit.zone) then return end
    end
    if hit.pile then self:openPile(hit) end
end

-- Opens the browser of a graveyard / banish / Extra Deck / Deck pile. hit: Board:hit result with a .pile.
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

    -- Closes the pile browser.
    local function close()
        if self.pileModal then self.pileModal:destroy() self.pileModal = nil end
    end
    if self.pileModal then self.pileModal:destroy() end
    self.pileModal = Modals.cardList({
        title = ("Player %d - %s (%d)"):format(p.controller + 1, names[p.location], #items),
        subtitle = actionable and "Click a highlighted card to use it." or nil,
        items = items, closeable = true, onClose = close,
        -- Item picker callback: shows the options of entry i in a popup menu. i: index into the entries list.
        onItem = actionable and function(i)
            local options = {}
            for k, option in ipairs(entries[i]) do options[k] = { label = option.label, value = option.response } end
            options[#options + 1] = { label = "Back", value = false }
            close()
            self.pileModal = Modals.choice({
                title = items[i].caption,
                options = options,
                -- Pile browser choice: closes the question and answers with the chosen response, or opens the pile list when none. response: protocol bytes or nil.
                onChoose = function(response)
                    close()
                    if response then self:respond(response) else self:openPile(hit) end
                end,
            })
        end or nil,
    })
end

-- The modal that currently has the focus, or nil. Leave question > pile browser > card reveal > prompt dialog.
function DuelScene:activeModal()
    if self.leaveModal then return self.leaveModal end
    if self.pileModal then return self.pileModal end
    if self.session.revealed and not self.session.finished then return self:revealModal() end
    if self.reveal then self.reveal.modal:destroy() self.reveal = nil end
    return self.prompt and self.prompt.modal or nil
end

-- Builds (once per reveal) the dialog that shows revealed cards. Returns the modal.
function DuelScene:revealModal()
    if not self.reveal or self.reveal.source ~= self.session.revealed then
        if self.reveal then self.reveal.modal:destroy() end
        local items = {}
        for i, c in ipairs(self.session.revealed.cards) do
            items[i] = { code = c.code, caption = db.getName(c.code) or "" }
        end
        self.reveal = {
            source = self.session.revealed,
            modal = Modals.cardList({
                title = "Revealed cards", items = items, closeable = true,
                -- Card reveal dialog closed: forgets the revealed cards and removes the dialog.
                onClose = function()
                    self.session.revealed = nil
                    if self.reveal then self.reveal.modal:destroy() self.reveal = nil end
                end,
            }),
        }
    end
    return self.reveal.modal
end

----------------------------------------------------------------------------------------------
-- HUD: life points, turn, chain, info panel, log, action bar
----------------------------------------------------------------------------------------------

-- Fills the info panel for a card. code: card code or nil for the hint; liveCard: field card (current ATK/DEF) or nil.
function DuelScene:showInfo(code, liveCard)
    local key = code and (tostring(code) .. tostring(liveCard and liveCard.attack) .. tostring(liveCard and liveCard.defense)) or false
    if key == self.shownInfo then return end
    self.shownInfo = key
    self.infoHint:setVisible(not code)
    self.infoCard:setVisible(code ~= nil)
    self.infoName:setVisible(code ~= nil)
    self.infoStats:setVisible(code ~= nil)
    self.infoDesc:setVisible(code ~= nil)
    if not code then return end
    local info = db.getCard(code)
    self.infoCard:setCard(code)
    self.infoName:setText(info and info:displayName() or ("#" .. code))
    self.infoStats:setText(table.concat(info and info:statLines(liveCard) or {}, "\n"))
    self.infoDesc:setText(info and info.desc or "")
end

-- Refreshes everything that follows the session state. modal: the active modal or nil.
function DuelScene:updateHud(modal)
    local session = self.session
    local snapshot = session.snapshot
    if not snapshot then return end
    local viewer = self.viewer

    for key, player in pairs({ top = 1 - viewer, bottom = viewer }) do
        local labels = self.lpLabels[key]
        labels.name:setText(("Player %d"):format(player + 1) .. (session.turnPlayer == player and "  *" or "")
            .. (session.localPlayer == player and "  (you)" or ""))
        labels.value:setText(math.max(snapshot.players[player].lp, 0))
    end
    self.turnLabels[1]:setText(("Turn %d"):format(session.turn))
    self.turnLabels[2]:setText(session.phase and text.phaseNames[session.phase] or "")
    self.turnLabels[3]:setText(("Player %d's turn"):format(session.turnPlayer + 1))

    -- chain list
    local CH = D.CHAIN
    self.chainHeading:setVisible(#snapshot.chain > 0)
    for i, link in ipairs(snapshot.chain) do
        local label = self.chainLines[i]
        if not label then
            label = Label.new({ parent = self.stage, x = CH.X, y = CH.Y + i * CH.LINE, w = CH.W, size = CH.FONT,
                color = K.COLOR.TEXT_SOFT, z = 2 })
            self.chainLines[i] = label
        end
        label:setVisible(true)
        local name = link.info and link.info.name or ("#" .. link.code)
        label:setText(("%d. %s"):format(i, name))
    end
    for i = #snapshot.chain + 1, #self.chainLines do self.chainLines[i]:setVisible(false) end

    -- hovered card -> info panel
    local mx, my = UI.mouse()
    local hover = (not modal) and self.board:hit(mx, my) or nil
    local hoverCard, hoverCode
    if hover and hover.card and Board.isVisible(hover.card, viewer) then
        hoverCard, hoverCode = hover.card, hover.card.code
    end
    if modal and modal.hoverCode then hoverCode = modal.hoverCode end
    self:showInfo(hoverCode, hoverCard)

    self:updateLog(session)

    -- action bar title and notice
    local title = self.prompt and self.prompt:getTitle() or ""
    if self.unsupported then title = "Unsupported request: " .. self.unsupported end
    if not self.prompt and session.waiting then title = "Waiting for the opponent..." end
    self.barTitle:setText(title)
    self.barNotice:setText(session.notice or "")
    for _, entry in ipairs(self.barButtons) do
        local enabled = entry.def.enabled
        if type(enabled) == "function" then enabled = enabled() end
        entry.button:setEnabled(enabled and true or false)
    end
end

-- Rewrites the log label when lines were added: the newest lines that fit, oldest at the top.
-- session: the session whose log is shown.
function DuelScene:updateLog(session)
    local LG = D.LOG
    if self.shownLog == #session.log then return end
    self.shownLog = #session.log
    local height = LG.H - (LG.MIN_Y - LG.Y) - LG.PAD_BOTTOM
    local used, first = 0, #session.log + 1
    for i = #session.log, 1, -1 do
        used = used + UI.wrappedHeight(session.log[i], LG.FONT, LG.TEXT_W)
        if used > height then break end
        first = i
    end
    local lines = {}
    for i = first, #session.log do lines[#lines + 1] = session.log[i] end
    -- the label is bottom-aligned, so the newest line always sits at the bottom of the panel
    self.logLabel:setText(table.concat(lines, "\n"))
end

-- Removes the buttons of the previous prompt from the action bar.
function DuelScene:clearBarButtons()
    for _, entry in ipairs(self.barButtons) do entry.button:destroy() end
    self.barButtons = {}
end

-- Creates one Button per entry of prompt.buttons, right-aligned in the action bar.
function DuelScene:rebuildBarButtons()
    self:clearBarButtons()
    local prompt = self.prompt
    if not prompt then return end
    local B = D.BAR
    local x = self.barW - B.MARGIN
    for i = #prompt.buttons, 1, -1 do
        local def = prompt.buttons[i]
        x = x - B.BUTTON_W
        local button = Button.new({
            parent = self.bar, x = x, y = B.BUTTON_Y - B.Y, w = B.BUTTON_W, h = B.BUTTON_H, size = B.BUTTON_FONT,
            -- Bar button click: runs the bar entry's action.
            label = def.label, z = 3, onClick = function() def.action() end,
        })
        self.barButtons[#self.barButtons + 1] = { button = button, def = def }
        x = x - B.BUTTON_GAP
    end
end

----------------------------------------------------------------------------------------------
-- Overlays: result screen, hotseat curtain, F3 debug
----------------------------------------------------------------------------------------------

-- Shows or hides the "pass the controls" curtain. on: boolean.
function DuelScene:setCurtain(on)
    self.curtain = on and true or false
    if self.curtainWidget then self.curtainWidget:destroy() self.curtainWidget = nil end
    if not self.curtain then return end
    local S = D.CURTAIN
    local widget = Panel.new({ parent = self.stage, x = 0, y = 0, w = UI.W, h = UI.H, fill = K.COLOR.CURTAIN_FILL,
        z = K.UI.DIALOG_Z + 500 })
    -- Clicking the curtain removes it (the next hotseat player takes over). event: the FlexLove event table.
    widget.element.onEvent = UI.guard(function(_, event)
        -- Curtain click: closes the curtain overlay (deferred so the click finishes first).
        if event.type == "click" then UI.defer(function() self:setCurtain(false) end) end
    end)
    Label.new({ parent = widget, x = 0, y = S.TITLE_Y, w = UI.W, size = S.TITLE_FONT, color = K.COLOR.TITLE,
        text = ("Player %d"):format(self.viewer + 1), align = "center", z = K.UI.DIALOG_Z + 501 })
    Label.new({ parent = widget, x = 0, y = S.HINT_Y, w = UI.W, size = S.HINT_FONT, color = K.COLOR.TEXT_BLURB,
        text = "Pass the controls over, then click to continue", align = "center", z = K.UI.DIALOG_Z + 501 })
    self.curtainWidget = widget
end

-- Creates / removes the result screen when the duel ends or the connection drops.
function DuelScene:updateOverlays()
    local session = self.session
    local over = session.finished or session.disconnected
    if over and not self.overlay then
        local R = D.RESULT
        local z = K.UI.DIALOG_Z + 400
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
        end
        local overlay = Panel.new({ parent = self.stage, x = 0, y = 0, w = UI.W, h = UI.H,
            fill = K.COLOR.BLACK, alpha = R.OVERLAY_ALPHA, z = z })
        -- The result screen swallows mouse events so nothing below it can be clicked.
        overlay.element.onEvent = function() end
        Label.new({ parent = overlay, x = 0, y = R.TITLE_Y, w = UI.W, size = R.FONT, color = K.COLOR.RESULT_TITLE,
            text = message, align = "center", z = z + 1 })
        if not session.finished then
            Label.new({ parent = overlay, x = 0, y = R.DETAIL_Y, w = UI.W, size = R.DETAIL_FONT,
                color = K.COLOR.DISCONNECT, text = session.disconnected, align = "center", z = z + 1 })
        end
        self.resultButton = Button.new({
            parent = overlay, x = UI.W / 2 - R.BUTTON_W / 2, y = R.BUTTON_Y, w = R.BUTTON_W, h = R.BUTTON_H,
            -- Back-to-menu click: leaves the duel and returns to the main menu.
            label = "Back to menu", size = R.BUTTON_FONT, z = z + 1, onClick = function() self.switch("menu") end,
        })
        self.overlay = overlay
    end
end

-- Shows or hides the F3 panel listing what the core offered and where each command landed on the board.
function DuelScene:toggleDebug()
    if self.debugPanel then
        self.debugPanel:destroy()
        self.debugPanel = nil
        return
    end
    local lines = {}
    for i, line in ipairs(self.prompt and self.prompt:debugReport() or { "(no prompt)" }) do lines[i] = line end
    -- Recent core / card-script messages: a script that fails to load leaves its card without effects
    local okEngine, engineDuel = pcall(require, "src.engine.duel") -- a network client may not load the core
    local logs = okEngine and engineDuel.recentLogs or {}
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Recent core / script messages (" .. #logs .. "):"
    for i = math.max(1, #logs - 12), #logs do lines[#lines + 1] = logs[i] end
    local w, h = 1380, math.min(900, 40 + #lines * 24)
    local z = K.UI.DIALOG_Z + 600
    self.debugPanel = Panel.standard({ parent = self.stage, x = 20, y = 20, w = w, h = h, alpha = 0.97, z = z })
    -- The debug panel swallows mouse events so nothing below it can be clicked.
    self.debugPanel.element.onEvent = function() end
    Label.new({ parent = self.debugPanel, x = 12, y = 10, w = w - 24, h = h - 20, size = K.FONT.SM,
        color = K.COLOR.TEXT_SOFT, text = table.concat(lines, "\n"), wrap = true, clip = true, z = z + 1 })
end

----------------------------------------------------------------------------------------------
-- Input
----------------------------------------------------------------------------------------------

-- Mouse wheel: scrolls the active card list. dx, dy: wheel movement.
function DuelScene:wheelmoved(dx, dy)
    local modal = self:activeModal()
    if modal and modal.wheelmoved then modal:wheelmoved(dx, dy) end
end

-- Key press. key: LÖVE key name. C toggles chaining, F3 shows the action debug panel, Esc asks to leave.
function DuelScene:keypressed(key)
    if UI.isTyping() then return end
    local modal = self:activeModal()
    if key == K.DEV.DEBUG_KEY then self:toggleDebug() return end
    if key == "c" and not modal and not self.curtain and not (self.session.finished or self.session.disconnected) then
        self:toggleChainMode()
    end
    if key == "escape" then
        if self.pileModal then self.pileModal:destroy() self.pileModal = nil return end
        if self.leaveModal then self.leaveModal:destroy() self.leaveModal = nil return end
        self.leaveModal = Modals.choice({
            title = "Leave the duel?",
            options = { { label = "Keep playing", value = false }, { label = "Leave", value = true } },
            -- Leave-the-duel question answered. leave: true to go back to the menu.
            onChoose = function(leave)
                if self.leaveModal then self.leaveModal:destroy() self.leaveModal = nil end
                if leave then self.switch("menu") end
            end,
        })
    end
end

-- Everything a test driver (src/game/uisim.lua) may do right now:
-- { curtain = bool, modal = list of actions or nil, cards = list of runnable board clicks, buttons = bar buttons }.
function DuelScene:automation()
    local out = { curtain = self.curtain, cards = {}, zones = {}, buttons = {} }
    local modal = self:activeModal()
    if modal then out.modal = modal:automation() end
    local prompt = self.prompt
    if prompt then
        if prompt.menu then
            out.menu = {}
            for i, button in ipairs(prompt.menu.buttons) do
                -- Automation hook: clicks the bar button this menu entry stands for.
                out.menu[i] = { label = button.label, run = function() button:click() end }
            end
        end
        for _, t in ipairs(self.board.targets or {}) do
            local cx, cy = t.rect.x + t.rect.w / 2, t.rect.y + t.rect.h / 2
            -- Clicks the board spot of this target as a player would (used by the UI simulator).
            local function press() self:onBoardPress(self.board:hit(cx, cy), cx, cy, 1) end
            if t.card and prompt:cardState(t.card) == "selectable" then
                out.cards[#out.cards + 1] = { run = press, pile = false }
            end
            if t.pile and prompt:pileState(t.pile.controller, t.pile.location) == "selectable" then
                out.cards[#out.cards + 1] = { run = press, pile = true }
            end
            if t.zone then
                local z = t.zone
                local state = prompt:zoneState(z.controller, z.location, z.sequence)
                    or (z.alt and prompt:zoneState(z.alt.controller, z.alt.location, z.alt.sequence))
                if state == "selectable" then out.zones[#out.zones + 1] = { run = press } end
            end
        end
    end
    for _, entry in ipairs(self.barButtons) do
        local enabled = entry.def.enabled
        if type(enabled) == "function" then enabled = enabled() end
        out.buttons[#out.buttons + 1] = { label = entry.def.label, enabled = enabled and true or false,
            -- Runs the bar button as if it had been clicked.
            run = function() entry.button:click() end }
    end
    return out
end

return DuelScene
