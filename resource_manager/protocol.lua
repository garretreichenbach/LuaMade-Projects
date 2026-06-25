-- /home/resource_manager/protocol.lua
-- Shared networking contract for the CargoControl fleet system.
--
-- All three programs (master control, station controller, ship controller)
-- speak this protocol over a LuaMade Network Module. Messages are JSON tables
-- carried on a single protocol mailbox; the `t` field selects the message type.
--
-- This module is loaded by the master control program. The standalone
-- ship_controller.lua and station_controller.lua embed an equivalent compact
-- copy so they can be dropped onto a computer as a single file.

local Protocol = {}

-- Mailbox name used for every CargoControl message.
Protocol.MAILBOX = "cargoctl"

-- Protocol version. Bumped if the wire format changes incompatibly.
Protocol.VERSION = 1

-- Message types.
Protocol.MSG = {
    -- Discovery
    DISCOVER  = "discover",   -- master -> broadcast: "who is out there?"
    ANNOUNCE  = "announce",   -- node   -> master:    "I exist, here is my info"
    WELCOME   = "welcome",    -- master -> node:      "registered, here is my host"

    -- Telemetry / heartbeats
    SHIP_STATUS    = "ship_status",     -- ship    -> master
    STATION_STATUS = "station_status",  -- station -> master

    -- Delivery control
    ORDER     = "order",      -- master -> ship: deliver from A to B
    ORDER_ACK = "order_ack",  -- ship   -> master: accepted / rejected
    PROGRESS  = "progress",   -- ship   -> master: stage transition
    RECALL    = "recall",     -- master -> ship: abort current order

    -- Rail docking handshake (a ship cannot undock itself; the station owns its
    -- docks and performs the disconnect on request).
    RELEASE   = "release",    -- ship    -> station: "transfer done, undock me"
    RELEASED  = "released",   -- station -> ship:    "you are clear to depart"
}

-- Node roles.
Protocol.ROLE = {
    MASTER  = "master",
    STATION = "station",
    SHIP    = "ship",
}

-- Station dock roles.
Protocol.DOCK = {
    SOURCE = "SOURCE",  -- cargo is picked up here (rail LOAD docks)
    DEST   = "DEST",    -- cargo is delivered here (rail UNLOAD docks)
    BOTH   = "BOTH",
}

-- Ship delivery stages, reported via PROGRESS.
Protocol.STAGE = {
    EN_ROUTE_PICKUP  = "EN_ROUTE_PICKUP",
    DOCKING_LOAD     = "DOCKING_LOAD",
    LOADING          = "LOADING",
    EN_ROUTE_DROPOFF = "EN_ROUTE_DROPOFF",
    DOCKING_UNLOAD   = "DOCKING_UNLOAD",
    UNLOADING        = "UNLOADING",
    DONE             = "DONE",
    FAILED           = "FAILED",
    IDLE             = "IDLE",
}

-- ============================================================================
-- Networking helpers
-- ============================================================================

-- Acquires the NetworkInterface from a Network Module on the given side.
-- Returns net, nil on success or nil, errmsg on failure.
function Protocol.openNet(side)
    side = side or "front"
    local nm = peripheral.wrapRelative(side, "networkmodule")
    if not nm then
        return nil, "No Network Module found on side '" .. tostring(side) .. "'"
    end
    local net = nm.getNet()
    if not net then
        return nil, "Network Module on side '" .. tostring(side) .. "' returned no net handle"
    end
    return net
end

-- Encodes a message table to a transport string, stamping version + mailbox.
function Protocol.encode(msg)
    msg.v = msg.v or Protocol.VERSION
    local ok, encoded = pcall(json.encode, msg)
    if ok then
        return encoded
    end
    return nil
end

-- Decodes a transport string back into a table, or nil on failure.
function Protocol.decode(raw)
    if type(raw) ~= "string" or raw == "" then
        return nil
    end
    local ok, data = pcall(json.decode, raw)
    if ok and type(data) == "table" then
        return data
    end
    return nil
end

-- Sends a typed message directly to a hostname.
function Protocol.send(net, host, msgType, payload)
    if not net or not host then return false end
    local msg = payload or {}
    msg.t = msgType
    local encoded = Protocol.encode(msg)
    if not encoded then return false end
    net.send(host, Protocol.MAILBOX, encoded)
    return true
end

-- Broadcasts a typed message to every reachable host.
function Protocol.broadcast(net, msgType, payload)
    if not net then return false end
    local msg = payload or {}
    msg.t = msgType
    local encoded = Protocol.encode(msg)
    if not encoded then return false end
    net.broadcast(Protocol.MAILBOX, encoded)
    return true
end

-- Drains all pending messages on the mailbox, invoking handler(msg, message)
-- for each decoded message. `message` is the raw NetworkInterface message
-- object (exposes getSender(), getTimestamp(), etc).
function Protocol.drain(net, handler)
    if not net then return 0 end
    local count = 0
    while net.hasMessage(Protocol.MAILBOX) do
        local message = net.receive(Protocol.MAILBOX)
        if not message then break end
        local decoded = Protocol.decode(message.getContent())
        if decoded then
            count = count + 1
            handler(decoded, message)
        end
    end
    return count
end

return Protocol
