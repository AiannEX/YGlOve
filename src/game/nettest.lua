-- Developer tool: plays a full duel between a host and a client inside one process over a
-- loopback TCP connection, with an autopilot on each side. Also checks hidden information.
--   love . --nettest [steps]
-- With opts.keepOpen the sessions are returned (stopped while the client has a request) for screenshots.
local socket = require("socket")
local ydk = require("src.engine.ydk")
local Lobby = require("src.net.lobby")
local Autopilot = require("src.game.autopilot")

-- Entry point of the network self-test: runs a duel over the connection layer. steps: max loop iterations (default 600), opts: optional settings table.
return function(steps, opts)
    steps = steps or 600
    opts = opts or {}
    local files = ydk.list()
    local deck = assert(ydk.load(assert(files[1], "no decks found")))

    local host = Lobby.host(17911, deck, { bindAddress = "127.0.0.1" })
    assert(not host.failed, host.failed)
    local join = Lobby.join("127.0.0.1", 17911, deck)

    local hostSession, clientSession
    local deadline = socket.gettime() + 10
    while not (hostSession and clientSession and clientSession.snapshot) do
        hostSession = hostSession or host:update()
        clientSession = clientSession or join:update()
        if clientSession then clientSession:update() end
        assert(not join.failed, join.failed)
        assert(socket.gettime() < deadline, "handshake timed out")
        socket.sleep(0.005)
    end
    print(("connected: host is player %d, client is player %d"):format(
        hostSession.localPlayer + 1, clientSession.localPlayer + 1))

    local pilots = { [hostSession] = Autopilot.new("random", 3), [clientSession] = Autopilot.new("random", 5) }
    local leaks, answered, notices = 0, { [hostSession] = 0, [clientSession] = 0 }, 0

    -- Counts cards of the host that the client can see although they should be hidden (hand, face-down cards).
    local function checkPrivacy()
        local snap = assert(clientSession.snapshot)
        local hostSeat = hostSession.localPlayer
        for _, card in ipairs(snap.players[hostSeat].hand) do
            if card.code ~= 0 then leaks = leaks + 1 end
        end
        for _, card in ipairs(snap.players[hostSeat].deck) do
            if card.code ~= 0 then leaks = leaks + 1 end
        end
    end

    local deadline2 = socket.gettime() + 120
    for _ = 1, steps * 20 do
        hostSession:update()
        clientSession:update()
        if opts.keepOpen and answered[hostSession] + answered[clientSession] >= steps and clientSession.request then break end
        local idle = true
        for _, session in ipairs({ hostSession, clientSession }) do
            if session.request then
                if session.notice then notices = notices + 1 end
                session:respond(pilots[session]:respond(session.request))
                answered[session] = answered[session] + 1
                idle = false
            end
        end
        if clientSession.snapshot then checkPrivacy() end
        if hostSession.finished and clientSession.finished then break end
        if answered[hostSession] + answered[clientSession] >= steps and not opts.keepOpen then break end
        if hostSession.disconnected or clientSession.disconnected then
            print("DISCONNECTED", hostSession.disconnected, clientSession.disconnected)
            break
        end
        if idle then socket.sleep(0.001) end
        assert(socket.gettime() < deadline2, "network duel stalled")
    end

    print(("answered: host=%d client=%d invalid-notices=%d"):format(answered[hostSession], answered[clientSession], notices))
    print(("host:   turn=%d finished=%s winner=%s"):format(hostSession.turn, tostring(hostSession.finished), tostring(hostSession.winner)))
    print(("client: turn=%d finished=%s winner=%s"):format(clientSession.turn, tostring(clientSession.finished), tostring(clientSession.winner)))
    print("hidden-information leaks seen by the client: " .. leaks)
    print(("LP host view %d/%d, client view %d/%d"):format(
        hostSession.snapshot.players[0].lp, hostSession.snapshot.players[1].lp,
        clientSession.snapshot.players[0].lp, clientSession.snapshot.players[1].lp))
    print(("log lines: host=%d client=%d"):format(#hostSession.log, #clientSession.log))

    if opts.keepOpen then return hostSession, clientSession end
    clientSession:destroy()
    hostSession:destroy()
end
