-- /home/station_controller.lua
-- CargoControl :: Station / Dock Controller
-- ----------------------------------------------------------------------------
-- Runs on the computer of a station that loads or unloads cargo ships through
-- rail LOAD / UNLOAD docks. It:
--   * registers the station (and its dock role) with the master control,
--   * watches which ships are docked and how full their holds are,
--   * detects when a load / unload transfer has completed,
--   * undocks finished ships (a ship cannot release itself from a rail),
--   * reports occupancy and storage levels back to the master.
--
-- In StarMade the rail LOAD / UNLOAD blocks perform the actual item movement
-- automatically while a ship sits on them, provided the station storage is
-- rail-linked. This controller supervises that process; it can optionally also
-- drive the transfer itself via the inventory API (see `activeTransfer`).
--
-- Standalone single-file program: drop it on the station computer, place a
-- Network Module beside the computer, and `run /home/station_controller.lua`.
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

local DOCK = { SOURCE = "SOURCE", DEST = "DEST", BOTH = "BOTH" }

-- ============================================================================
-- Configuration
-- ============================================================================

local CONFIG_PATH = "/home/station_controller.json"

local DEFAULTS = {
    netSide          = "front",         -- side the Network Module is on
    masterHost       = "cargo-master",  -- hostname of the master control computer
    hostname         = "cargo-dock-01", -- this station's network hostname
    displayName      = "Dock 01",       -- friendly name shown on the dashboard
    role             = "SOURCE",         -- SOURCE | DEST | BOTH
    storageInventory = "Cargo",         -- named inventory holding station cargo
    shipCargoInventory = "Cargo",       -- named inventory ships use for cargo
    -- Optional manual dock block coordinates (LOCAL block coords on this station).
    -- Ships navigate to the resolved world position of these blocks before
    -- snapping onto the rail, which makes auto-docking far more reliable than
    -- aiming at the station centre. `dockPos` is used for whichever role applies;
    -- loadDockPos / unloadDockPos override it per-direction (useful for BOTH).
    dockPos          = nil,             -- {x, y, z} primary dock rail block
    loadDockPos      = nil,             -- {x, y, z} rail LOAD block (pickup)
    unloadDockPos    = nil,             -- {x, y, z} rail UNLOAD block (delivery)
    heartbeatSec     = 3,               -- telemetry interval
    pollSec          = 1,               -- monitor tick
    transferStable   = 4,               -- polls of no change == transfer complete
    autoReleaseSec   = 120,             -- safety: undock any ship docked longer than this
    activeTransfer   = false,           -- also move items via the inventory API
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
    pcall(function() fs.write(CONFIG_PATH, json.encode(cfg)) end)
end

-- ============================================================================
-- Helpers
-- ============================================================================

local function sleep(sec) util.sleep(math.floor((sec or 0) * 1000)) end
local function nowSec() return (util.now() or 0) / 1000 end

local function vecToTable(v)
    if not v then return nil end
    return { x = v.getX(), y = v.getY(), z = v.getZ() }
end

local log, setDisplay
do
    local display
    log = function(msg)
        console.print("[dock] " .. msg)
        if display then pcall(function() display.setText(cfg.displayName .. "\n" .. msg) end) end
    end
    setDisplay = function(d) display = d end
end

-- ============================================================================
-- Hardware handles
-- ============================================================================

local net
local entity   -- this station's Entity

local function openNet()
    local nm = peripheral.wrapRelative(cfg.netSide, "networkmodule")
    if not nm then return nil, "No Network Module on side '" .. tostring(cfg.netSide) .. "'" end
    return nm.getNet()
end

local function getStorage()
    if not entity then return nil end
    return entity.getNamedInventory(cfg.storageInventory)
end

-- Resolves a LOCAL dock block coordinate to its WORLD position {x,y,z}, or nil.
local function resolveDockWorld(localPos)
    if not localPos or not entity then return nil end
    local ok, world = pcall(function()
        local blk = entity.getBlockAt(vec3i(localPos.x, localPos.y, localPos.z))
        if not blk then return nil end
        return vecToTable(blk.getWorldPos():floorToVec3i())
    end)
    if ok then return world end
    return nil
end

-- Effective per-direction dock coords: explicit override, else the shared dockPos
-- when this station fills that role.
local function effLoadDockPos()
    if cfg.loadDockPos then return cfg.loadDockPos end
    if cfg.role == DOCK.SOURCE or cfg.role == DOCK.BOTH then return cfg.dockPos end
    return nil
end

local function effUnloadDockPos()
    if cfg.unloadDockPos then return cfg.unloadDockPos end
    if cfg.role == DOCK.DEST or cfg.role == DOCK.BOTH then return cfg.dockPos end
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
    local storage = getStorage()
    local payload = {
        role = "station",
        dockRole = cfg.role,
        host = cfg.hostname,
        name = cfg.displayName,
        entityId = entity and entity.getId() or nil,
        sector = entity and vecToTable(entity.getSector()) or nil,
        inventory = cfg.storageInventory,
        volume = storage and storage.getVolume() or 0,
        loadDockWorld = resolveDockWorld(effLoadDockPos()),
        unloadDockWorld = resolveDockWorld(effUnloadDockPos()),
    }
    payload.t = MSG.ANNOUNCE; payload.v = VERSION
    local ok, encoded = pcall(json.encode, payload)
    if ok then pcall(function() net.broadcast(MAILBOX, encoded) end) end
    send(cfg.masterHost, MSG.ANNOUNCE, payload)
end

-- ============================================================================
-- Dock supervision
-- ============================================================================
-- Per-docked-ship transfer tracking, keyed by docked entity id.
--   { entityId, ship(Entity), dockedAt, lastVol, stable, done }

local tracked = {}

-- Optional: drive the transfer through the inventory API as a fallback for
-- setups where the rail blocks are not storage-linked. Best-effort.
local function activeMove(shipCargo, storage)
    if not cfg.activeTransfer or not shipCargo or not storage then return end
    pcall(function()
        if cfg.role == DOCK.SOURCE then
            -- Push station storage into the ship.
            local items = storage.getItems()
            if items then storage.transferTo(shipCargo, items) end
        elseif cfg.role == DOCK.DEST then
            -- Pull the ship's cargo into station storage.
            local items = shipCargo.getItems()
            if items then shipCargo.transferTo(storage, items) end
        end
    end)
end

-- Returns true when this ship's transfer looks complete for our dock role.
local function transferComplete(rec, shipCargo)
    if not shipCargo then return true end
    local vol = shipCargo.getVolume()
    if cfg.role == DOCK.SOURCE then
        if shipCargo.isFull() then return true end
    else -- DEST (and BOTH treated as unload when receiving)
        if shipCargo.isEmpty() then return true end
    end
    if vol == rec.lastVol then
        rec.stable = (rec.stable or 0) + 1
    else
        rec.stable = 0
    end
    rec.lastVol = vol
    -- For SOURCE we require the hold to actually contain something before
    -- declaring "stable", so we don't undock before loading even starts.
    if cfg.role == DOCK.SOURCE and vol <= 0 then return false end
    return (rec.stable or 0) >= cfg.transferStable
end

-- Finds a nearby RemoteEntity by id. `undockEntity` requires a RemoteEntity
-- argument; the Entity handles from getDocked() are NOT RemoteEntity instances,
-- so we resolve a proper RemoteEntity from a sector scan to undock by id.
local function findRemoteById(id)
    local ok, near = pcall(function() return entity.getNearbyEntities() end)
    if not ok or not near then return nil end
    for _, r in ipairs(near) do
        if r.getId() == id then return r end
    end
    return nil
end

local function undock(rec)
    if not rec then return end
    local remote = findRemoteById(rec.entityId)
    if remote then
        pcall(function() entity.undockEntity(remote) end)
        log("released ship " .. tostring(rec.entityId))
    else
        log("WARN: could not resolve RemoteEntity to undock ship " .. tostring(rec.entityId))
    end
    -- Tell the ship it is clear (best-effort; it also detects parent == nil).
    if rec.host then send(rec.host, MSG.RELEASED, { host = cfg.hostname }) end
end

-- Scans currently docked entities and advances each one's transfer state.
local function superviseDocks()
    local ok, docked = pcall(function() return entity.getDocked() end)
    if not ok or not docked then docked = {} end

    local present = {}
    for _, ship in ipairs(docked) do
        local id = ship.getId()
        present[id] = true
        local rec = tracked[id]
        if not rec then
            rec = { entityId = id, ship = ship, dockedAt = nowSec(), lastVol = -1, stable = 0, done = false }
            tracked[id] = rec
            log("ship " .. tostring(id) .. " (" .. tostring(ship.getName()) .. ") docked")
        else
            rec.ship = ship
        end

        if not rec.done then
            local shipCargo = nil
            pcall(function() shipCargo = ship.getNamedInventory(cfg.shipCargoInventory) end)
            activeMove(shipCargo, getStorage())

            local timedOut = (nowSec() - rec.dockedAt) >= cfg.autoReleaseSec
            if transferComplete(rec, shipCargo) or timedOut then
                rec.done = true
                if timedOut then log("auto-release timeout for ship " .. tostring(id)) end
                undock(rec)
            end
        end
    end

    -- Forget ships that are no longer docked.
    for id in pairs(tracked) do
        if not present[id] then tracked[id] = nil end
    end
end

-- ============================================================================
-- Main loop
-- ============================================================================

local function main()
    loadConfig()

    local block = console.getBlock()
    entity = block.getEntity()
    if not entity then
        console.print("[dock] FATAL: not running on a station entity")
        return
    end

    local err
    net, err = openNet()
    if not net then
        console.print("[dock] FATAL: " .. tostring(err))
        return
    end
    pcall(function() net.setHostname(cfg.hostname) end)

    if cfg.displaySide then
        local d = peripheral.wrapRelative(cfg.displaySide, "display")
        if d then setDisplay(d) end
    end

    log("online as '" .. cfg.hostname .. "' role=" .. cfg.role)
    announce()

    local lastBeat = 0
    while true do
        -- 1. Inbound messages.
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
                elseif msg.t == MSG.RELEASE then
                    -- A ship reports its transfer is done; undock it by id.
                    local id = msg.entityId
                    if id and tracked[id] then
                        tracked[id].host = msg.host
                        tracked[id].done = true
                        undock(tracked[id])
                    else
                        -- Fall back: if only one ship is docked, release it.
                        local only, count = nil, 0
                        for _, rec in pairs(tracked) do only = rec; count = count + 1 end
                        if count == 1 and only then
                            only.host = msg.host
                            only.done = true
                            undock(only)
                        end
                    end
                end
            end
        end

        -- 2. Supervise docked ships.
        superviseDocks()

        -- 3. Heartbeat telemetry.
        local t = nowSec()
        if t - lastBeat >= cfg.heartbeatSec then
            lastBeat = t
            local storage = getStorage()
            local occupied = next(tracked) ~= nil
            send(cfg.masterHost, MSG.STATION_STATUS, {
                host = cfg.hostname,
                name = cfg.displayName,
                dockRole = cfg.role,
                entityId = entity.getId(),
                sector = vecToTable(entity.getSector()),
                occupied = occupied,
                volume = storage and storage.getVolume() or 0,
                loadDockWorld = resolveDockWorld(effLoadDockPos()),
                unloadDockWorld = resolveDockWorld(effUnloadDockPos()),
            })
        end

        sleep(cfg.pollSec)
    end
end

main()
