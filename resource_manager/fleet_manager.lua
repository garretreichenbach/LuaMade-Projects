-- /home/resource_manager/fleet_manager.lua
-- CargoControl :: Fleet & Node Registry (master side)
--
-- Maintains the live registry of cargo ships and dock stations discovered over
-- the network, dispatches delivery ORDERs to ships, and folds ship/station
-- telemetry back into the RequestManager. This is the coordination brain of the
-- master control program.

local Protocol = package.loaded.protocol or dofile("/home/resource_manager/protocol.lua")

local FleetManager = {}
FleetManager.__index = FleetManager

local function nowSec()
    if type(util) == "table" and type(util.now) == "function" then
        local ok, ts = pcall(util.now)
        if ok and type(ts) == "number" then return ts / 1000 end
    end
    return 0
end

-- Ship states surfaced to the dashboard.
FleetManager.STATUS = {
    UNKNOWN    = "UNKNOWN",
    IDLE       = "IDLE",
    ASSIGNED   = "ASSIGNED",
    IN_TRANSIT = "IN_TRANSIT",
    LOADING    = "LOADING",
    UNLOADING  = "UNLOADING",
    DOCKED     = "DOCKED",
    OFFLINE    = "OFFLINE",
}

-- Maps ship-reported delivery stages to dashboard ship states.
local STAGE_TO_STATUS = {
    EN_ROUTE_PICKUP  = FleetManager.STATUS.IN_TRANSIT,
    DOCKING_LOAD     = FleetManager.STATUS.IN_TRANSIT,
    LOADING          = FleetManager.STATUS.LOADING,
    EN_ROUTE_DROPOFF = FleetManager.STATUS.IN_TRANSIT,
    DOCKING_UNLOAD   = FleetManager.STATUS.IN_TRANSIT,
    UNLOADING        = FleetManager.STATUS.UNLOADING,
    DONE             = FleetManager.STATUS.IDLE,
    FAILED           = FleetManager.STATUS.IDLE,
    IDLE             = FleetManager.STATUS.IDLE,
}

-- ============================================================================
-- Constructor
-- ============================================================================

-- net:            NetworkInterface handle (nil in demo mode).
-- requestManager: RequestManager instance.
-- cfg:            master config table (hostname, staleTimeoutSec, ...).
function FleetManager.new(net, requestManager, cfg)
    local self = setmetatable({}, FleetManager)
    self.net = net
    self.requestManager = requestManager
    self.cfg = cfg or {}

    -- host -> ship record { host, name, entityId, sector, status, requestId, volume, lastSeen }
    self.ships = {}
    -- host -> station record { host, name, entityId, sector, dockRole, occupied, volume, lastSeen }
    self.stations = {}

    return self
end

-- ============================================================================
-- Networking
-- ============================================================================

function FleetManager:discover()
    if self.net then
        Protocol.broadcast(self.net, Protocol.MSG.DISCOVER, { host = self.cfg.hostname })
    end
end

-- Drains and processes all pending network messages. Call every tick.
function FleetManager:pump()
    if not self.net then return end
    local rm = self.requestManager
    Protocol.drain(self.net, function(msg)
        local t = msg.t
        if t == Protocol.MSG.ANNOUNCE then
            self:_onAnnounce(msg)
        elseif t == Protocol.MSG.SHIP_STATUS then
            self:_onShipStatus(msg)
        elseif t == Protocol.MSG.STATION_STATUS then
            self:_onStationStatus(msg)
        elseif t == Protocol.MSG.PROGRESS then
            self:_onProgress(msg)
        elseif t == Protocol.MSG.ORDER_ACK then
            self:_onOrderAck(msg)
        end
    end)
    self:pruneStale()
end

function FleetManager:_onAnnounce(msg)
    if msg.role == "ship" then
        self:_upsertShip(msg.host, msg)
        -- Welcome the ship so it learns our hostname for direct messaging.
        if self.net then
            Protocol.send(self.net, msg.host, Protocol.MSG.WELCOME, { host = self.cfg.hostname })
        end
    elseif msg.role == "station" then
        self:_upsertStation(msg.host, msg)
        if self.net then
            Protocol.send(self.net, msg.host, Protocol.MSG.WELCOME, { host = self.cfg.hostname })
        end
    end
end

function FleetManager:_upsertShip(host, data)
    if not host then return end
    local rec = self.ships[host] or { host = host, status = FleetManager.STATUS.IDLE }
    rec.name = data.name or rec.name or host
    rec.entityId = data.entityId or rec.entityId
    rec.sector = data.sector or rec.sector
    rec.lastSeen = nowSec()
    self.ships[host] = rec
    return rec
end

function FleetManager:_upsertStation(host, data)
    if not host then return end
    local rec = self.stations[host] or { host = host }
    rec.name = data.name or rec.name or host
    rec.entityId = data.entityId or rec.entityId
    rec.sector = data.sector or rec.sector
    rec.dockRole = data.dockRole or rec.dockRole or "SOURCE"
    rec.inventory = data.inventory or rec.inventory
    if data.volume ~= nil then rec.volume = data.volume end
    if data.occupied ~= nil then rec.occupied = data.occupied end
    if data.loadDockWorld ~= nil then rec.loadDockWorld = data.loadDockWorld end
    if data.unloadDockWorld ~= nil then rec.unloadDockWorld = data.unloadDockWorld end
    rec.lastSeen = nowSec()
    self.stations[host] = rec
    return rec
end

function FleetManager:_onShipStatus(msg)
    local rec = self:_upsertShip(msg.host, msg)
    if not rec then return end
    rec.volume = msg.volume or rec.volume
    rec.requestId = msg.requestId
    if msg.docked and (msg.state == "IDLE") then
        rec.status = FleetManager.STATUS.DOCKED
    elseif msg.state == "IDLE" and not rec.requestId then
        rec.status = FleetManager.STATUS.IDLE
    end
end

function FleetManager:_onStationStatus(msg)
    self:_upsertStation(msg.host, msg)
end

function FleetManager:_onProgress(msg)
    local rec = self.ships[msg.host]
    if rec then
        rec.status = STAGE_TO_STATUS[msg.stage] or rec.status
        rec.volume = msg.volume or rec.volume
        if msg.sector then rec.sector = msg.sector end
    end

    local rm = self.requestManager
    local reqId = msg.requestId
    if not rm or not reqId then return end

    local S = Protocol.STAGE
    rm:setStage(reqId, msg.stage)
    if msg.stage == S.LOADING then
        rm:markPickup(reqId)
    elseif msg.stage == S.EN_ROUTE_DROPOFF or msg.stage == S.DOCKING_UNLOAD
        or msg.stage == S.UNLOADING then
        rm:markDelivering(reqId)
    elseif msg.stage == S.DONE then
        rm:complete(reqId)
        if rec then rec.requestId = nil; rec.status = FleetManager.STATUS.IDLE end
    elseif msg.stage == S.FAILED then
        rm:fail(reqId, msg.reason or "ship reported failure")
        if rec then rec.requestId = nil; rec.status = FleetManager.STATUS.IDLE end
    end
end

function FleetManager:_onOrderAck(msg)
    local rec = self.ships[msg.host]
    if not rec then return end
    if msg.accept == false then
        -- Ship rejected (busy); release the request back to pending.
        if rec.requestId and self.requestManager then
            local req = self.requestManager:get(rec.requestId)
            if req then self.requestManager:_transition(rec.requestId, "PENDING", { shipHost = nil }) end
        end
        rec.requestId = nil
        rec.status = FleetManager.STATUS.IDLE
    end
end

-- Drops nodes we have not heard from within the stale window.
function FleetManager:pruneStale()
    local timeout = self.cfg.staleTimeoutSec or 30
    local cutoff = nowSec() - timeout
    for host, rec in pairs(self.ships) do
        if (rec.lastSeen or 0) < cutoff then self.ships[host] = nil end
    end
    for host, rec in pairs(self.stations) do
        if (rec.lastSeen or 0) < cutoff then self.stations[host] = nil end
    end
end

-- ============================================================================
-- Assignment & dispatch
-- ============================================================================

-- Finds the first idle ship and dispatches the given request to it.
-- Returns the ship record on success, nil otherwise.
function FleetManager:assignFleet(requestId)
    local rm = self.requestManager
    local req = rm and rm:get(requestId)
    if not req then return nil end

    local ship = self:_firstIdleShip()
    if not ship then return nil end

    -- Resolve pickup / dropoff station records for routing.
    local pickup  = self:_stationFor(req.sourceHost, req.source)
    local dropoff = self:_stationFor(req.destHost, req.destination)
    if not pickup or not dropoff then return nil end

    ship.requestId = requestId
    ship.status = FleetManager.STATUS.ASSIGNED
    rm:assign(requestId, ship.host)

    self:_dispatchOrder(ship, req, pickup, dropoff)
    return ship
end

function FleetManager:_firstIdleShip()
    for _, ship in pairs(self.ships) do
        if not ship.requestId and
           (ship.status == FleetManager.STATUS.IDLE
            or ship.status == FleetManager.STATUS.DOCKED) then
            return ship
        end
    end
    return nil
end

function FleetManager:_stationFor(host, name)
    if host and self.stations[host] then return self.stations[host] end
    if name then
        for _, st in pairs(self.stations) do
            if st.name == name then return st end
        end
    end
    return nil
end

function FleetManager:_dispatchOrder(ship, req, pickup, dropoff)
    if not self.net then return end
    Protocol.send(self.net, ship.host, Protocol.MSG.ORDER, {
        requestId = req.id,
        pickup = {
            host = pickup.host, name = pickup.name,
            entityId = pickup.entityId, sector = pickup.sector,
            dockPos = pickup.loadDockWorld,   -- exact world dock point, if set
        },
        dropoff = {
            host = dropoff.host, name = dropoff.name,
            entityId = dropoff.entityId, sector = dropoff.sector,
            dockPos = dropoff.unloadDockWorld,
        },
        cargo = req.cargo or {},
    })
end

-- Aborts a request's ship and releases it.
function FleetManager:recall(requestId)
    for _, ship in pairs(self.ships) do
        if ship.requestId == requestId then
            if self.net then
                Protocol.send(self.net, ship.host, Protocol.MSG.RECALL, { requestId = requestId })
            end
            ship.requestId = nil
            ship.status = FleetManager.STATUS.IDLE
        end
    end
end

function FleetManager:releaseFleet(host)
    local ship = self.ships[host]
    if ship then
        ship.requestId = nil
        ship.status = FleetManager.STATUS.IDLE
    end
end

-- ============================================================================
-- Queries (used by the dashboard)
-- ============================================================================

function FleetManager:getFleetList()
    local list = {}
    for _, s in pairs(self.ships) do table.insert(list, s) end
    table.sort(list, function(a, b) return tostring(a.host) < tostring(b.host) end)
    return list
end

function FleetManager:getStationList()
    local list = {}
    for _, s in pairs(self.stations) do table.insert(list, s) end
    table.sort(list, function(a, b) return tostring(a.name or a.host) < tostring(b.name or b.host) end)
    return list
end

function FleetManager:getSources()
    local list = {}
    for _, s in pairs(self.stations) do
        if s.dockRole == "SOURCE" or s.dockRole == "BOTH" then table.insert(list, s) end
    end
    table.sort(list, function(a, b) return tostring(a.name) < tostring(b.name) end)
    return list
end

function FleetManager:getDestinations()
    local list = {}
    for _, s in pairs(self.stations) do
        if s.dockRole == "DEST" or s.dockRole == "BOTH" then table.insert(list, s) end
    end
    table.sort(list, function(a, b) return tostring(a.name) < tostring(b.name) end)
    return list
end

function FleetManager:countByStatus()
    local counts = {}
    for _, s in pairs(FleetManager.STATUS) do counts[s] = 0 end
    for _, ship in pairs(self.ships) do
        counts[ship.status] = (counts[ship.status] or 0) + 1
    end
    return counts
end

function FleetManager:getIdleCount()
    local n = 0
    for _, ship in pairs(self.ships) do
        if not ship.requestId and
           (ship.status == FleetManager.STATUS.IDLE
            or ship.status == FleetManager.STATUS.DOCKED) then
            n = n + 1
        end
    end
    return n
end

-- ============================================================================
-- Demo seeding (UI testing without hardware)
-- ============================================================================

function FleetManager:seedDemo()
    self.ships["cargo-ship-01"] = { host = "cargo-ship-01", name = "Hauler Alpha",
        status = FleetManager.STATUS.IDLE, sector = { x = 2, y = 2, z = 0 }, lastSeen = nowSec() }
    self.ships["cargo-ship-02"] = { host = "cargo-ship-02", name = "Hauler Beta",
        status = FleetManager.STATUS.IDLE, sector = { x = 2, y = 2, z = 0 }, lastSeen = nowSec() }
    self.stations["cargo-dock-ore"] = { host = "cargo-dock-ore", name = "Ore Field Alpha",
        dockRole = "SOURCE", sector = { x = 5, y = 3, z = -1 }, entityId = 1001,
        volume = 4200, occupied = false, lastSeen = nowSec() }
    self.stations["cargo-dock-hub"] = { host = "cargo-dock-hub", name = "Central Hub",
        dockRole = "DEST", sector = { x = 2, y = 2, z = 0 }, entityId = 1002,
        volume = 800, occupied = false, lastSeen = nowSec() }
    -- Demo nodes never go stale.
    self.cfg.staleTimeoutSec = math.huge
end

return FleetManager
