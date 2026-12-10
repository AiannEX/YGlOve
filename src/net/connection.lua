-- Non-blocking TCP connection that exchanges serialized tables.
-- Framing: [u32 big-endian length][payload]. Call poll() every frame.
local socket = require("socket")
local serialize = require("src.net.serialize")

local Connection = {}
Connection.__index = Connection

local MAX_FRAME = 8 * 1024 * 1024
local PING_INTERVAL = 5
local TIMEOUT = 30

-- Wraps a connected TCP socket into a Connection (non-blocking, with input/output buffers). sock: LuaSocket TCP socket.
local function wrap(sock)
    sock:settimeout(0)
    sock:setoption("tcp-nodelay", true)
    local self = setmetatable({
        socket = sock, inbuf = "", outbuf = "", closed = false, error = nil,
        lastReceived = socket.gettime(), lastPing = socket.gettime(),
    }, Connection)
    return self
end

-- Wraps an accepted socket.
function Connection.accepted(sock) return wrap(sock) end

-- Starts connecting to host:port. The connection is usable once connected() is true.
function Connection.connect(host, port, timeout)
    local sock = (host:find(":", 1, true) and socket.tcp or socket.tcp4 or socket.tcp)() -- ":" = IPv6 literal
    sock:settimeout(0)
    local self = wrap(sock)
    self.pending = { host = host, port = port, deadline = socket.gettime() + (timeout or 10) }
    self.socket:setoption("tcp-nodelay", true)
    return self
end

-- Advances a pending connect. Returns true when connected (or never pending).
function Connection:connected()
    local pending = self.pending
    if not pending then return not self.closed end
    local ok, err = self.socket:connect(pending.host, pending.port)
    if ok or err == "already connected" then
        self.pending = nil
        self.lastReceived = socket.gettime()
        return true
    end
    if err ~= "timeout" and err ~= "Operation already in progress" and err ~= "Operation would block" then
        self:fail("Could not connect: " .. tostring(err))
    elseif socket.gettime() > pending.deadline then
        self:fail("Could not connect: timed out")
    end
    return false
end

-- Closes the connection because of an error. reason: text shown to the player.
function Connection:fail(reason)
    if self.closed then return end
    self.closed, self.error = true, reason
    self.socket:close()
end

-- Closes the connection normally after sending what is still queued.
function Connection:close()
    if not self.closed then
        self:flush()
        self.closed = true
        self.socket:close()
    end
end

-- Sends as much of the queued output as the socket accepts right now.
function Connection:flush()
    if self.closed or self.pending or #self.outbuf == 0 then return end
    local sent, err, partial = self.socket:send(self.outbuf)
    local sentCount = sent or partial
    if sentCount and sentCount > 0 then self.outbuf = self.outbuf:sub(sentCount + 1) end
    if not sent and err ~= "timeout" then self:fail("Connection lost") end
end

-- Queues a table for sending.
function Connection:send(message)
    if self.closed then return end
    local payload = serialize.encode(message)
    local sentCount = #payload
    local header = string.char(math.floor(sentCount / 16777216) % 256, math.floor(sentCount / 65536) % 256,
        math.floor(sentCount / 256) % 256, sentCount % 256)
    self.outbuf = self.outbuf .. header .. payload
    self:flush()
end

-- Reads whatever has arrived. Returns an array of decoded messages ("ping" is handled here).
function Connection:poll()
    local messages = {}
    if self.closed or not self:connected() then return messages end

    self:flush()
    if socket.gettime() - self.lastPing > PING_INTERVAL then
        self.lastPing = socket.gettime()
        self:send({ t = "ping" })
    end

    while true do
        local data, err, partial = self.socket:receive(65536)
        local chunk = data or partial
        if chunk and #chunk > 0 then
            self.inbuf = self.inbuf .. chunk
            self.lastReceived = socket.gettime()
        end
        if err == "closed" then
            self:fail("Connection closed by the other side")
            break
        elseif err and err ~= "timeout" then
            self:fail("Connection lost")
            break
        elseif err == "timeout" then
            break
        end
    end

    while #self.inbuf >= 4 do
        local byte1, byte2, byte3, byte4 = self.inbuf:byte(1, 4)
        local length = byte1 * 16777216 + byte2 * 65536 + byte3 * 256 + byte4
        if length > MAX_FRAME then
            self:fail("Protocol error: oversized message")
            break
        end
        if #self.inbuf < 4 + length then break end
        local payload = self.inbuf:sub(5, 4 + length)
        self.inbuf = self.inbuf:sub(5 + length)
        local message, why = serialize.decode(payload)
        if type(message) ~= "table" then
            self:fail("Protocol error: " .. tostring(why))
            break
        end
        if message.t ~= "ping" then messages[#messages + 1] = message end
    end

    if not self.closed and socket.gettime() - self.lastReceived > TIMEOUT then
        self:fail("Connection timed out")
    end
    return messages
end

----------------------------------------------------------------------------------------------
-- Listening socket
----------------------------------------------------------------------------------------------

local Server = {}
Server.__index = Server

-- bindAddress defaults to every IPv4 interface; use "127.0.0.1" for same-machine play only.
-- (A plain socket.tcp() bound to "*" can end up IPv6-only on Windows, which IPv4 clients cannot reach.)
function Connection.listen(port, bindAddress)
    local sock = (socket.tcp4 or socket.tcp)()
    sock:setoption("reuseaddr", true)
    local ok, err = sock:bind(bindAddress or "0.0.0.0", port)
    if not ok then
        sock:close()
        return nil, "Could not listen on port " .. port .. ": " .. tostring(err)
    end
    ok, err = sock:listen(1)
    if not ok then
        sock:close()
        return nil, "Could not listen on port " .. port .. ": " .. tostring(err)
    end
    sock:settimeout(0)
    return setmetatable({ socket = sock, port = port }, Server)
end

-- Returns a Connection for a waiting client, or nil.
function Server:accept()
    local client = self.socket:accept()
    if client then return Connection.accepted(client) end
end

-- Stops listening for new connections.
function Server:close() self.socket:close() end

-- Addresses other players can use to reach this machine, best first. The first entry is the
-- adapter the operating system would use to reach the internet/LAN (found by "connecting" a UDP
-- socket, which sends nothing); the rest are the other adapters (VPNs, virtual machines, ...).
function Connection.localAddresses()
    local found, seen = {}, {}
    -- Remembers an address if it is a usable one for other players (not loopback or link-local). ip: dotted address or nil.
    local function add(ip)
        if ip and not seen[ip] and ip ~= "0.0.0.0" and not ip:match("^127%.") and not ip:match("^169%.254%.") then
            seen[ip] = true
            found[#found + 1] = ip
        end
    end

    for _, target in ipairs({ "8.8.8.8", "192.168.0.1", "10.0.0.1" }) do
        local udp = socket.udp()
        if udp:setpeername(target, 80) then add((udp:getsockname())) end
        udp:close()
        if #found > 0 then break end
    end

    -- Looks up this machine's addresses through DNS. Returns the lookup results.
    local ok, _, resolved = pcall(function() return socket.dns.toip(socket.dns.gethostname()) end)
    if ok and type(resolved) == "table" then
        for _, ip in ipairs(resolved.ip or {}) do add(ip) end
    end
    return found
end

return Connection
