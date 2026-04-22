-- /bin/resource_manager.lua
-- ResourceManager - Automated Fleet Cargo Delivery System
-- Main entry point: loads modules, seeds demo data, and runs the POC dashboard.
-- Created by DovTech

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

local Config         = load_module("config")
local RequestManager = load_module("request_manager")
local FleetManager   = load_module("fleet_manager")
local RMGui          = load_module("gui")

-- ============================================================================
-- Initialize managers
-- ============================================================================

local cfg = Config.load()
local rm = RequestManager.new(cfg.requestHistoryLimit)
local fm = FleetManager.new(nil, rm) -- entity=nil for POC demo

-- ============================================================================
-- Seed demo data (only on first run)
-- ============================================================================

-- Homebase
local homebase = Config.loadHomebase()
if not homebase then
    homebase = Config.setHomebase("Central Hub", "2:2:0", "Cargo")
end

-- Extraction stations
local stations = Config.loadStations()
if not next(stations) then
    Config.addStation(stations, "Ore Field Alpha", "5:3:-1", "Cargo", { "Iron Ore", "Copper Ore" })
    Config.addStation(stations, "Crystal Mine", "8:1:2", "Cargo", { "Crystal Composite" })
    Config.addStation(stations, "Gas Harvester", "-2:4:0", "Cargo", { "Threns Gas", "Nocx Gas" })
    stations = Config.loadStations()
end

-- Demo fleets
if not next(fm.fleets) then
    fm.fleets[1] = {
        id = 1, name = "Hauler Alpha",
        status = FleetManager.STATUS.IDLE,
        members = { { name = "HA-01" }, { name = "HA-02" } },
        assignedRequestId = nil,
        sector = "2:2:0",
    }
    fm.fleets[2] = {
        id = 2, name = "Hauler Beta",
        status = FleetManager.STATUS.IDLE,
        members = { { name = "HB-01" } },
        assignedRequestId = nil,
        sector = "2:2:0",
    }
    fm.fleets[3] = {
        id = 3, name = "Hauler Gamma",
        status = FleetManager.STATUS.DOCKED,
        members = { { name = "HG-01" }, { name = "HG-02" }, { name = "HG-03" } },
        assignedRequestId = nil,
        sector = "2:2:0",
    }
    fm.fleets[4] = {
        id = 4, name = "Hauler Delta",
        status = FleetManager.STATUS.IDLE,
        members = { { name = "HD-01" }, { name = "HD-02" } },
        assignedRequestId = nil,
        sector = "2:2:0",
    }
end

-- Seed initial requests if none exist
if next(rm.requests) == nil then
    rm:createRequest({
        source = "Ore Field Alpha",
        destination = homebase.name,
        notes = "Iron ore pickup",
    })
    rm:createRequest({
        source = "Crystal Mine",
        destination = homebase.name,
        notes = "Crystal composite delivery",
    })
end

-- ============================================================================
-- Callbacks for GUI buttons
-- ============================================================================

local callbacks = {}

function callbacks.onToggleAutomation()
    cfg.automationEnabled = not cfg.automationEnabled
    Config.save(cfg)
end

function callbacks.onNewRequest()
    -- Pick a random extraction station as the source.
    local stationList = {}
    for _, st in pairs(stations) do
        table.insert(stationList, st)
    end
    if #stationList == 0 then return nil end
    local src = stationList[math.random(#stationList)]
    return rm:createRequest({
        source = src.name,
        destination = homebase.name,
        notes = "Manual cargo request",
    })
end

function callbacks.onAssign()
    local pending = rm:getPending()
    if #pending == 0 then return nil, nil end
    local fleet = fm:assignFleet(pending[1].id)
    if fleet then
        return fleet, pending[1]
    end
    return nil, nil
end

function callbacks.onAdvance()
    -- Advance the oldest active request to the next lifecycle stage.
    local active = rm:getActive()
    if #active == 0 then return nil end

    -- Sort oldest first for advancement.
    table.sort(active, function(a, b) return a.createdAt < b.createdAt end)
    local req = active[1]

    if req.status == RequestManager.STATUS.ASSIGNED then
        rm:markPickup(req.id)
        -- Update fleet status.
        for _, f in pairs(fm.fleets) do
            if f.assignedRequestId == req.id then
                f.status = FleetManager.STATUS.LOADING
            end
        end
        return string.format("Request #%d: fleet arrived at %s, loading cargo.", req.id, req.source or "?")

    elseif req.status == RequestManager.STATUS.PICKUP then
        rm:markDelivering(req.id)
        for _, f in pairs(fm.fleets) do
            if f.assignedRequestId == req.id then
                f.status = FleetManager.STATUS.IN_TRANSIT
            end
        end
        return string.format("Request #%d: cargo loaded, delivering to %s.", req.id, req.destination or "?")

    elseif req.status == RequestManager.STATUS.DELIVERING then
        rm:complete(req.id)
        for _, f in pairs(fm.fleets) do
            if f.assignedRequestId == req.id then
                fm:releaseFleet(f.id)
            end
        end
        return string.format("Request #%d: delivery complete!", req.id)
    end

    return nil
end

function callbacks.onCancel()
    local pending = rm:getPending()
    if #pending == 0 then return nil end
    local req = pending[1]
    rm:cancel(req.id)
    return req
end

-- ============================================================================
-- Create and run the dashboard
-- ============================================================================

local manager = RMGui.createDashboard(rm, fm, cfg, stations, homebase, callbacks)
manager:run()
