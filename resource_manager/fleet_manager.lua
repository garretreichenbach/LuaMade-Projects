-- /lib/fleet_manager.lua
-- ResourceManager Fleet Manager
-- Tracks known fleets, polls live status from the game API,
-- and assigns fleets to pending delivery requests.

local FleetManager = {}
FleetManager.__index = FleetManager

local function nowMs()
    if type(util) == "table" and type(util.now) == "function" then
        local ok, ts = pcall(util.now)
        if ok and type(ts) == "number" then
            return ts
        end
    end
    return 0
end

-- Fleet status values surfaced to the dashboard.
FleetManager.STATUS = {
    UNKNOWN    = "UNKNOWN",
    IDLE       = "IDLE",
    ASSIGNED   = "ASSIGNED",
    IN_TRANSIT = "IN_TRANSIT",
    LOADING    = "LOADING",
    UNLOADING  = "UNLOADING",
    DOCKED     = "DOCKED",
}

-- ============================================================================
-- Constructor
-- ============================================================================

-- entity: the Entity object for the station this computer lives on (nil for POC).
-- requestManager: RequestManager instance.
function FleetManager.new(entity, requestManager)
    local self = setmetatable({}, FleetManager)
    self.entity = entity
    self.requestManager = requestManager

    -- id -> { id, name, sector, members, status, assignedRequestId }
    self.fleets = {}

    return self
end

-- ============================================================================
-- Fleet polling (call periodically from main loop)
-- ============================================================================

-- Refreshes fleet data by querying nearby entities through the game API.
function FleetManager:poll()
    if not self.entity then
        return
    end

    local nearby = self.entity.getNearbyEntities(3) or {}
    local seenFleets = {}

    for _, remote in ipairs(nearby) do
        if remote.isInFleet and remote.isInFleet() then
            local fleet = remote.getFleet and remote.getFleet()
            if fleet then
                local fid = fleet.getId()
                if not seenFleets[fid] then
                    seenFleets[fid] = fleet
                end
            end
        end
    end

    for fid, fleet in pairs(seenFleets) do
        local record = self.fleets[fid] or { id = fid, assignedRequestId = nil }
        record.name = fleet.getName()
        record.sector = fleet.getSector()

        local members = {}
        for _, member in ipairs(fleet.getMembers() or {}) do
            table.insert(members, {
                name = member.getName and member.getName() or "?",
                sector = member.getSector and member.getSector() or nil,
            })
        end
        record.members = members

        -- Derive status from fleet command if not manually assigned.
        if not record.assignedRequestId then
            local cmd = fleet.getCurrentCommand and fleet.getCurrentCommand()
            if cmd then
                local cmdName = type(cmd) == "table" and (cmd.getCommand and cmd.getCommand() or tostring(cmd)) or tostring(cmd)
                if cmdName == "IDLE" then
                    record.status = FleetManager.STATUS.IDLE
                else
                    record.status = FleetManager.STATUS.IN_TRANSIT
                end
            else
                record.status = FleetManager.STATUS.IDLE
            end
        end

        self.fleets[fid] = record
    end
end

-- ============================================================================
-- Assignment
-- ============================================================================

-- Finds the first idle fleet and assigns it to requestId.
-- Returns the fleet record on success, nil otherwise.
function FleetManager:assignFleet(requestId)
    for fid, fleet in pairs(self.fleets) do
        if fleet.status == FleetManager.STATUS.IDLE and not fleet.assignedRequestId then
            fleet.assignedRequestId = requestId
            fleet.status = FleetManager.STATUS.ASSIGNED
            self.requestManager:assign(requestId, fid)
            return fleet
        end
    end
    return nil
end

-- Releases a fleet back to IDLE and clears its request association.
function FleetManager:releaseFleet(fleetId)
    local fleet = self.fleets[fleetId]
    if fleet then
        fleet.assignedRequestId = nil
        fleet.status = FleetManager.STATUS.IDLE
    end
end

-- ============================================================================
-- Queries
-- ============================================================================

function FleetManager:getFleetList()
    local list = {}
    for _, f in pairs(self.fleets) do
        table.insert(list, f)
    end
    table.sort(list, function(a, b) return tostring(a.id) < tostring(b.id) end)
    return list
end

function FleetManager:countByStatus()
    local counts = {}
    for _, s in pairs(FleetManager.STATUS) do
        counts[s] = 0
    end
    for _, f in pairs(self.fleets) do
        counts[f.status] = (counts[f.status] or 0) + 1
    end
    return counts
end

function FleetManager:getIdleCount()
    return self:countByStatus()[FleetManager.STATUS.IDLE] or 0
end

return FleetManager
