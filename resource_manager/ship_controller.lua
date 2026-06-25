-- /home/ship_controller.lua
-- CargoControl :: Ship Controller
-- ----------------------------------------------------------------------------
-- Runs on the computer of a single cargo ship. Receives delivery ORDERs from
-- the master control program and autonomously:
--   1. flies to the pickup station's sector,
--   2. approaches and docks to its nearest rail LOAD dock,
--   3. waits for cargo to load, then requests release,
--   4. flies to the dropoff station's sector,
--   5. approaches and docks to its nearest rail UNLOAD dock,
--   6. waits for cargo to drain, requests release, and reports DONE.
--
-- This is a standalone single-file program: drop it on the ship's computer,
-- place a Network Module beside the computer, and `run /home/ship_controller.lua`.
--
-- Requirements on the ship:
--   * Computer Block running this script.
--   * Network Module adjacent (default side "front").
--   * A Rail Docker block (its local block coordinates go in the config).
--   * A cargo inventory (Storage) named to match `cargoInventory` (default "Cargo").
--   * AI Module so the ship can self-navigate.
-- ----------------------------------------------------------------------------

-- ============================================================================
-- Embedded protocol (mirror of protocol.lua)
-- ============================================================================

local MAILBOX = "cargoctl"
local VERSION = 1

local MSG = {
    DISCOVER = "discover", ANNOUNCE = "announce", WELCOME = "welcome",
    SHIP_STATUS = "ship_status", STATION_STATUS = "station_status",
    ORDER = "order", ORDER_ACK = "order_ack", PROGRESS = "progress",
    RECALL = "recall", RELEASE = "release", RELEASED = "released",
}

local STAGE = {
    EN_ROUTE_PICKUP = "EN_ROUTE_PICKUP", DOCKING_LOAD = "DOCKING_LOAD",
    LOADING = "LOADING", EN_ROUTE_DROPOFF = "EN_ROUTE_DROPOFF",
    DOCKING_UNLOAD = "DOCKING_UNLOAD", UNLOADING = "UNLOADING",
    DONE = "DONE", FAILED = "FAILED", IDLE = "IDLE",
}

-- ============================================================================
-- Configuration
-- ============================================================================

local CONFIG_PATH = "/home/ship_controller.json"

local DEFAULTS = {
    netSide        = "front",        -- side the Network Module is on
    masterHost     = "cargo-master", -- hostname of the master control computer
    hostname       = "cargo-ship-01",-- this ship's network hostname
    cargoInventory = "Cargo",        -- named inventory used for cargo
    dockerPos      = nil,            -- {x, y, z} local coords of the Rail Docker block
    dockerSide     = nil,            -- OR a side adjacent to the computer ("bottom", ...)
    displaySide    = nil,            -- optional side of a Display Module for status
    homeSector     = nil,            -- {x, y, z} sector to idle in when free (optional)
    heartbeatSec   = 3,              -- telemetry interval
    pollSec        = 1,              -- state-machine tick
    arriveRadius   = 75,             -- "in the neighbourhood" radius (blocks)
    dockRadius     = 6,              -- how close to nudge the docker to a rail
    dockAttempts   = 30,             -- docking retries before failing
    transferStable = 4,              -- polls of no inventory change == transfer done
    travelTimeout  = 180,            -- seconds before a leg is declared failed
}

local cfg = {}
for k, v in pairs(DEFAULTS) do cfg[k] = v end

local function loadConfig()
    if fs.exists(CONFIG_PATH) then
        local raw = fs.read(CONFIG_PATH)
        if raw and raw ~= "" then
            local ok, data = pcall(json.decode, raw)
            if ok and type(data) == "table" then
                for k, v in pairs(data) do
                    -- Treat JSON null as "unset" so optional fields stay nil.
                    if v ~= nil and v ~= json.null then cfg[k] = v end
                end
            end
        end
    end
    -- Persist the merged config back so the player has a template to edit.
    pcall(function() fs.write(CONFIG_PATH, json.encode(cfg)) end)
end

-- ============================================================================
-- Small helpers
-- ============================================================================

local function sleep(sec) util.sleep(math.floor((sec or 0) * 1000)) end
local function nowSec() return (util.now() or 0) / 1000 end

local log, setDisplay
do
    local display
    log = function(msg)
        console.print("[ship] " .. msg)
        if display then pcall(function() display.setText("Cargo Ship\n" .. msg) end) end
    end
    setDisplay = function(d) display = d end
end

local function vecToTable(v)
    if not v then return nil end
    return { x = v.getX(), y = v.getY(), z = v.getZ() }
end

local function sectorEquals(secVec, tbl)
    if not secVec or not tbl then return false end
    return secVec.getX() == tbl.x and secVec.getY() == tbl.y and secVec.getZ() == tbl.z
end

-- ============================================================================
-- Hardware handles
-- ============================================================================

local net
local entity          -- this ship's Entity
local ai              -- this ship's EntityAI

local function openNet()
    local nm = peripheral.wrapRelative(cfg.netSide, "networkmodule")
    if not nm then return nil, "No Network Module on side '" .. tostring(cfg.netSide) .. "'" end
    return nm.getNet()
end

-- Resolves the ship's Rail Docker block from config (position preferred, else side).
local function getDockerBlock()
    if cfg.dockerPos and entity then
        local p = cfg.dockerPos
        local ok, blk = pcall(function()
            return entity.getBlockAt(vec3i(p.x, p.y, p.z))
        end)
        if ok and blk then return blk end
    end
    if cfg.dockerSide then
        local blk = peripheral.getRelative(cfg.dockerSide)
        if blk then return blk end
    end
    return nil
end

local function getCargo()
    if not entity then return nil end
    return entity.getNamedInventory(cfg.cargoInventory)
end

-- Finds a nearby entity by id (preferred) or name.
local function findStation(entityId, name)
    if not entity then return nil end
    local ok, near = pcall(function() return entity.getNearbyEntities() end)
    if not ok or not near then return nil end
    for _, r in ipairs(near) do
        local rid = r.getId()
        if (entityId and rid == entityId) or (name and r.getName() == name) then
            return r
        end
    end
    return nil
end

-- ============================================================================
-- Messaging
-- ============================================================================

local function send(host, msgType, payload)
    if not net or not host then return end
    local msg = payload or {}
    msg.t = msgType
    msg.v = VERSION
    local ok, encoded = pcall(json.encode, msg)
    if ok then pcall(function() net.send(host, MAILBOX, encoded) end) end
end

local function announce()
    local payload = {
        role = "ship",
        host = cfg.hostname,
        name = entity and entity.getName() or cfg.hostname,
        entityId = entity and entity.getId() or nil,
        sector = entity and vecToTable(entity.getSector()) or nil,
        capacity = nil,
    }
    -- Broadcast so the master discovers us even if its host is unknown.
    payload.t = MSG.ANNOUNCE; payload.v = VERSION
    local ok, encoded = pcall(json.encode, payload)
    if ok then pcall(function() net.broadcast(MAILBOX, encoded) end) end
    -- Also direct, in case broadcast scope is limited.
    send(cfg.masterHost, MSG.ANNOUNCE, payload)
end

local function reportProgress(requestId, stage, extra)
    local cargo = getCargo()
    local payload = extra or {}
    payload.host = cfg.hostname
    payload.requestId = requestId
    payload.stage = stage
    payload.sector = entity and vecToTable(entity.getSector()) or nil
    payload.volume = cargo and cargo.getVolume() or 0
    send(cfg.masterHost, MSG.PROGRESS, payload)
    log(stage .. (requestId and (" (req #" .. requestId .. ")") or ""))
end

-- ============================================================================
-- Navigation primitives
-- ============================================================================

local function ensureAI()
    if not ai then return false end
    if not ai.isActive() then pcall(function() ai.setActive(true) end) end
    return true
end

-- Travels to a target sector, returning true on arrival, false on timeout.
local function travelToSector(sector)
    if not sector then return false end
    ensureAI()
    local deadline = nowSec() + cfg.travelTimeout
    pcall(function() ai.moveToSector(vec3i(sector.x, sector.y, sector.z)) end)
    while nowSec() < deadline do
        if sectorEquals(entity.getSector(), sector) then
            pcall(function() ai.stopNavigation() end)
            return true
        end
        -- Re-issue the move command periodically in case the AI settled early.
        pcall(function() ai.moveToSector(vec3i(sector.x, sector.y, sector.z)) end)
        sleep(2)
    end
    return false
end

-- Closes in on a station's dock, then attempts to dock to a load/unload rail.
-- railKind: "load" or "unload". `dockPos` is an optional {x,y,z} world position
-- of the exact dock rail block (from the order) to aim at instead of the station
-- centre. Returns true once docked (getParent ~= nil).
local function approachAndDock(station, railKind, dockPos)
    local docker = getDockerBlock()
    if not docker then
        log("ERROR: no Rail Docker block resolved (set dockerPos/dockerSide)")
        return false
    end
    ensureAI()

    for attempt = 1, cfg.dockAttempts do
        if entity.getParent() then return true end -- already docked

        -- Refresh the station handle (positions can drift / scan can miss a frame).
        local target = station
        if not target then return false end

        -- Prefer the manually-configured dock block position when provided;
        -- otherwise aim at the station centre.
        local approach
        if dockPos then
            approach = vec3i(dockPos.x, dockPos.y, dockPos.z)
        elseif target.getPos() then
            approach = target.getPos():floorToVec3i()
        end
        if approach then
            pcall(function() ai.navigateToPos(approach, cfg.arriveRadius) end)
        end

        -- Once roughly in range, try to snap onto the nearest matching rail.
        local close = approach and ai.hasReachedPos(approach, cfg.arriveRadius)
        if close then
            pcall(function() ai.navigateToPos(approach, cfg.dockRadius) end)
            sleep(1)
            if railKind == "load" then
                pcall(function() entity.dockToNearestLoadDock(target, docker) end)
            else
                pcall(function() entity.dockToNearestUnloadDock(target, docker) end)
            end
            sleep(1)
            if entity.getParent() then
                pcall(function() ai.stopNavigation() end)
                return true
            end
        end
        sleep(cfg.pollSec)
    end
    return entity.getParent() ~= nil
end

-- Waits for a cargo transfer to settle. mode "load" finishes when volume stops
-- rising (or hold is full); mode "unload" finishes when the cargo is empty.
local function waitForTransfer(mode, requestId)
    local cargo = getCargo()
    if not cargo then
        log("WARN: cargo inventory '" .. cfg.cargoInventory .. "' not found")
        return true
    end
    local last = cargo.getVolume()
    local stable = 0
    local deadline = nowSec() + cfg.travelTimeout
    while nowSec() < deadline do
        sleep(cfg.pollSec)
        local vol = cargo.getVolume()
        if mode == "unload" then
            if cargo.isEmpty() then return true end
        else -- load
            if cargo.isFull() then return true end
        end
        if vol == last then
            stable = stable + 1
            if stable >= cfg.transferStable then
                -- For loading we require we actually received something.
                if mode == "load" and vol <= 0 then
                    stable = 0 -- keep waiting; nothing has arrived yet
                else
                    return true
                end
            end
        else
            stable = 0
        end
        last = vol
    end
    return true -- timed out: proceed rather than hang forever
end

-- Asks the station to undock us and waits until we are free.
local function requestRelease(stationHost)
    local payload = { host = cfg.hostname, entityId = entity.getId() }
    if stationHost then send(stationHost, MSG.RELEASE, payload) end
    local deadline = nowSec() + 30
    while nowSec() < deadline do
        if not entity.getParent() then return true end
        sleep(cfg.pollSec)
        -- Re-send periodically in case the station missed it.
        if stationHost then send(stationHost, MSG.RELEASE, payload) end
    end
    return entity.getParent() == nil
end

-- ============================================================================
-- Order execution (runs the full delivery as a blocking routine)
-- ============================================================================

local currentRequestId = nil

local function runDelivery(order)
    local req = order.requestId
    currentRequestId = req
    local pickup  = order.pickup or {}
    local dropoff = order.dropoff or {}

    -- Leg 1: travel to pickup sector.
    reportProgress(req, STAGE.EN_ROUTE_PICKUP, { target = pickup.name })
    if not travelToSector(pickup.sector) then
        reportProgress(req, STAGE.FAILED, { reason = "could not reach pickup sector" })
        return false
    end

    -- Leg 2: find + dock to a load dock.
    reportProgress(req, STAGE.DOCKING_LOAD, { target = pickup.name })
    local station = findStation(pickup.entityId, pickup.name)
    if not station or not approachAndDock(station, "load", pickup.dockPos) then
        reportProgress(req, STAGE.FAILED, { reason = "could not dock at pickup" })
        return false
    end

    -- Leg 3: load cargo.
    reportProgress(req, STAGE.LOADING, { target = pickup.name })
    waitForTransfer("load", req)
    requestRelease(pickup.host)

    -- Leg 4: travel to dropoff sector.
    reportProgress(req, STAGE.EN_ROUTE_DROPOFF, { target = dropoff.name })
    if not travelToSector(dropoff.sector) then
        reportProgress(req, STAGE.FAILED, { reason = "could not reach dropoff sector" })
        return false
    end

    -- Leg 5: find + dock to an unload dock.
    reportProgress(req, STAGE.DOCKING_UNLOAD, { target = dropoff.name })
    station = findStation(dropoff.entityId, dropoff.name)
    if not station or not approachAndDock(station, "unload", dropoff.dockPos) then
        reportProgress(req, STAGE.FAILED, { reason = "could not dock at dropoff" })
        return false
    end

    -- Leg 6: unload cargo.
    reportProgress(req, STAGE.UNLOADING, { target = dropoff.name })
    waitForTransfer("unload", req)
    requestRelease(dropoff.host)

    reportProgress(req, STAGE.DONE, {})
    currentRequestId = nil

    -- Optionally return to a home sector to idle.
    if cfg.homeSector then travelToSector(cfg.homeSector) end
    return true
end

-- ============================================================================
-- Main loop
-- ============================================================================

local function main()
    loadConfig()

    local block = console.getBlock()
    entity = block.getEntity()
    if not entity then
        console.print("[ship] FATAL: not running on a ship entity")
        return
    end
    ai = entity.getAI()

    local err
    net, err = openNet()
    if not net then
        console.print("[ship] FATAL: " .. tostring(err))
        return
    end
    pcall(function() net.setHostname(cfg.hostname) end)

    if cfg.displaySide then
        local d = peripheral.wrapRelative(cfg.displaySide, "display")
        if d then setDisplay(d) end
    end

    log("online as '" .. cfg.hostname .. "', master=" .. cfg.masterHost)
    announce()

    local lastBeat = 0
    while true do
        -- 1. Drain inbound messages.
        while net.hasMessage(MAILBOX) do
            local message = net.receive(MAILBOX)
            if not message then break end
            local ok, msg = pcall(json.decode, message.getContent())
            if ok and type(msg) == "table" then
                if msg.t == MSG.DISCOVER then
                    cfg.masterHost = msg.host or cfg.masterHost
                    announce()
                elseif msg.t == MSG.WELCOME then
                    cfg.masterHost = msg.host or cfg.masterHost
                elseif msg.t == MSG.ORDER then
                    if not currentRequestId then
                        send(cfg.masterHost, MSG.ORDER_ACK,
                            { host = cfg.hostname, requestId = msg.requestId, accept = true })
                        runDelivery(msg)            -- blocking; runs the whole trip
                    else
                        send(cfg.masterHost, MSG.ORDER_ACK,
                            { host = cfg.hostname, requestId = msg.requestId, accept = false,
                              reason = "busy" })
                    end
                elseif msg.t == MSG.RECALL then
                    if msg.requestId == currentRequestId then
                        currentRequestId = nil
                        pcall(function() ai.stopNavigation() end)
                        log("order recalled")
                    end
                end
            end
        end

        -- 2. Heartbeat telemetry.
        local t = nowSec()
        if t - lastBeat >= cfg.heartbeatSec then
            lastBeat = t
            local cargo = getCargo()
            send(cfg.masterHost, MSG.SHIP_STATUS, {
                host = cfg.hostname,
                name = entity.getName(),
                entityId = entity.getId(),
                sector = vecToTable(entity.getSector()),
                state = currentRequestId and "BUSY" or "IDLE",
                requestId = currentRequestId,
                volume = cargo and cargo.getVolume() or 0,
                docked = entity.getParent() ~= nil,
            })
        end

        sleep(cfg.pollSec)
    end
end

main()
