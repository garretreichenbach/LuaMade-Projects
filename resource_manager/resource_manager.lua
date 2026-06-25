-- /home/resource_manager/resource_manager.lua
-- CargoControl :: Master Control Program
-- ----------------------------------------------------------------------------
-- The central dashboard that coordinates the cargo fleet. It discovers cargo
-- ships and dock stations on the network, lets the player queue deliveries
-- between docks, dispatches ships to fulfil them, and tracks every request to
-- completion. Ships run ship_controller.lua; docks run station_controller.lua.
--
-- Setup:
--   * Computer Block + adjacent Network Module (side configured in config).
--   * run /home/resource_manager/resource_manager.lua
-- ----------------------------------------------------------------------------

-- ============================================================================
-- Module loading
-- ============================================================================

local _dir = "/home/resource_manager"
local function load_module(name)
    if not package.loaded[name] then
        package.loaded[name] = dofile(_dir .. "/" .. name .. ".lua") or true
    end
    return package.loaded[name]
end

local Protocol       = load_module("protocol")
local Config         = load_module("config")
local RequestManager = load_module("request_manager")
local FleetManager   = load_module("fleet_manager")
local RMGui          = load_module("gui")

-- ============================================================================
-- Boot: config, network, managers
-- ============================================================================

local cfg = Config.load()

-- Acquire the network handle (nil in demo mode / when no module is present).
local net, netErr = Protocol.openNet(cfg.netSide)
if net then
    pcall(function() net.setHostname(cfg.hostname) end)
else
    console.print("[master] WARNING: " .. tostring(netErr))
    console.print("[master] Running without networking (UI only).")
end

-- The station/entity this master lives on (used for homebase defaults).
local entity = nil
do
    local ok, blk = pcall(function() return console.getBlock() end)
    if ok and blk then
        local okE, e = pcall(function() return blk.getEntity() end)
        if okE then entity = e end
    end
end

local rm = RequestManager.new(cfg.requestHistoryLimit)
local fm = FleetManager.new(net, rm, cfg)

if cfg.demoMode then
    fm:seedDemo()
    console.print("[master] Demo mode: seeded fake ships and docks.")
end

-- Static homebase/stations from config remain available as informational data.
local homebase = Config.loadHomebase()
local stations = Config.loadStations()

-- Kick off discovery so live nodes register quickly.
fm:discover()
local lastDiscover = (util.now() or 0) / 1000

-- ============================================================================
-- Coordination pump (driven from the GUI refresh each frame)
-- ============================================================================

-- Round-robin cursors for New Request.
local srcCursor, dstCursor = 0, 0

local function runAutomation()
    if not cfg.automationEnabled then return end
    if fm:getIdleCount() <= 0 then return end
    local pending = rm:getPending()
    for _, req in ipairs(pending) do
        if fm:getIdleCount() <= 0 then break end
        fm:assignFleet(req.id)
    end
end

local function pump()
    fm:pump()

    local t = (util.now() or 0) / 1000
    if t - lastDiscover >= (cfg.discoverIntervalSec or 15) then
        lastDiscover = t
        fm:discover()
    end

    runAutomation()
end

-- ============================================================================
-- GUI callbacks
-- ============================================================================

local callbacks = {}

callbacks.onPump = pump

function callbacks.onToggleAutomation()
    cfg.automationEnabled = not cfg.automationEnabled
    Config.save(cfg)
end

function callbacks.onDiscover()
    fm:discover()
    return true
end

-- Creates a delivery between a live SOURCE dock and a live DEST dock.
function callbacks.onNewRequest()
    local sources = fm:getSources()
    local dests   = fm:getDestinations()
    if #sources == 0 or #dests == 0 then
        return nil, "Need at least one SOURCE dock and one DEST dock online."
    end
    srcCursor = (srcCursor % #sources) + 1
    dstCursor = (dstCursor % #dests) + 1
    local src = sources[srcCursor]
    local dst = dests[dstCursor]
    return rm:createRequest({
        source      = src.name,
        sourceHost  = src.host,
        destination = dst.name,
        destHost    = dst.host,
        notes       = "Cargo run",
    })
end

-- Assigns the oldest pending request to an idle ship and dispatches it.
function callbacks.onAssign()
    local pending = rm:getPending()
    if #pending == 0 then return nil, nil end
    table.sort(pending, function(a, b) return a.createdAt < b.createdAt end)
    for _, req in ipairs(pending) do
        local ship = fm:assignFleet(req.id)
        if ship then return ship, req end
    end
    return nil, nil
end

function callbacks.onCancel()
    local pending = rm:getPending()
    if #pending == 0 then return nil end
    local req = pending[1]
    rm:cancel(req.id)
    return req
end

-- ============================================================================
-- Run the dashboard
-- ============================================================================

local manager = RMGui.createDashboard(rm, fm, cfg, stations, homebase, callbacks)
manager:run()
