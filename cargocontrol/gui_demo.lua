-- /bin/gui_demo.lua
-- cargocontrol - Working Demo Dashboard
-- Integrates RequestManager and FleetManager with seeded demo data.
-- Buttons perform real manager operations; stats refresh every frame.

-- dofile() can load any sandbox path; require() only searches /lib/.
-- Pre-populate package.loaded so nested require() calls inside sibling
-- modules (e.g. fleet_manager -> config) also hit the cache.
local _dir = "/home/cargocontrol"
local function load_module(name)
    if not package.loaded[name] then
        package.loaded[name] = dofile(_dir .. "/" .. name .. ".lua") or true
    end
    return package.loaded[name]
end

load_module("config")           -- fleet_manager needs this; cache it first
local gui            = load_module("gui_lib")
local RequestManager = load_module("request_manager")
local FleetManager   = load_module("fleet_manager")

-- ============================================================================
-- Managers
-- ============================================================================

local rm = RequestManager.new(50)
-- entity=nil: poll() is a no-op, which is fine for demo seeding below.
local fm = FleetManager.new(nil, rm, nil)

-- Seed demo fleets directly (normally populated by fm:poll() with live ships).
fm.fleets[1] = {
    id = 1, name = "Alpha Fleet",
    status = FleetManager.SHIP_STATUS.IDLE,
    members = { { name = "AFS-01" }, { name = "AFS-02" } },
    assignedRequestId = nil,
    sector = "2:3:0",
}
fm.fleets[2] = {
    id = 2, name = "Beta Fleet",
    status = FleetManager.SHIP_STATUS.IN_TRANSIT,
    members = { { name = "BFS-01" } },
    assignedRequestId = nil,
    sector = "4:1:-1",
}
fm.fleets[3] = {
    id = 3, name = "Gamma Fleet",
    status = FleetManager.SHIP_STATUS.REPAIRING,
    members = { { name = "GFS-01" }, { name = "GFS-02" }, { name = "GFS-03" } },
    assignedRequestId = nil,
    sector = "2:3:0",
}
fm.fleets[4] = {
    id = 4, name = "Delta Fleet",
    status = FleetManager.SHIP_STATUS.DOCKED,
    members = { { name = "DFS-01" }, { name = "DFS-02" } },
    assignedRequestId = nil,
    sector = "0:0:0",
}

-- Seed demo requests only on a fresh disk (no saved requests yet).
if next(rm.requests) == nil then
    rm:createRequest({
        type = RequestManager.TYPE.CARGO,
        source = "Orion Station", destination = "Cygnus Depot",
        notes = "Iron ore delivery",
    })
    rm:createRequest({
        type = RequestManager.TYPE.RESUPPLY,
        destination = "Outpost-7",
        notes = "Food and medical supplies",
    })
    local active = rm:createRequest({
        type = RequestManager.TYPE.CARGO,
        source = "Delta Base", destination = "Alpha Station",
        notes = "Construction materials",
    })
    rm:assign(active.id, 2)  -- assign to Beta Fleet
    fm.fleets[2].assignedRequestId = active.id
    fm.fleets[2].status = FleetManager.SHIP_STATUS.ASSIGNED
end

-- ============================================================================
-- Status message (updated by button callbacks, shown in status bar)
-- ============================================================================

local lastActionMsg = "Ready. Use the controls below to manage fleets and requests."

-- ============================================================================
-- GUI component declarations
-- ============================================================================

local manager = gui.GUIManager.new()
local DEMO_RUN_SECONDS = 15 * 60
local MOUSE_OFFSET_X = 0
local MOUSE_OFFSET_Y = 0
manager:setDataRefreshMs(500)   -- refresh data labels every 500 ms when idle
manager:setMouseOffset(MOUSE_OFFSET_X, MOUSE_OFFSET_Y)
manager:setBackgroundColor(0.03, 0.04, 0.07, 1.0)

-- Opaque cover layer to mask terminal text under the dashboard.
local coverPanel = gui.Panel.new(0, 0, 0, 0, "")
coverPanel:setLayer("background")
coverPanel:setBackgroundColor(0.03, 0.04, 0.07, 1.0)
coverPanel:setBorderColor(0.0, 0.0, 0.0, 0.0)

-- ---- Root panel ----
local rootPanel = gui.Panel.new(0, 0, 0, 0, "CargoControl Dashboard")
rootPanel:setBackgroundColor(0.04, 0.06, 0.11, 1.0)
rootPanel:setBorderColor(0.3, 0.55, 0.95, 0.9)

-- ---- Overview panel ----
local overviewPanel = gui.Panel.new(0, 0, 0, 0, "Overview")
overviewPanel:setBackgroundColor(0.07, 0.09, 0.14, 1.0)
overviewPanel:setBorderColor(0.25, 0.45, 0.85, 0.75)

local overviewFleetText = gui.Text.new(0, 0, "")
overviewFleetText:setColor(0.65, 0.82, 1.0, 1.0)

local overviewReqText = gui.Text.new(0, 0, "")
overviewReqText:setColor(0.65, 0.82, 1.0, 1.0)

overviewPanel:addChild(overviewFleetText)
overviewPanel:addChild(overviewReqText)

-- ---- Fleet panel ----
local fleetPanel = gui.Panel.new(0, 0, 0, 0, "Fleets")
fleetPanel:setBackgroundColor(0.07, 0.09, 0.14, 1.0)
fleetPanel:setBorderColor(0.25, 0.45, 0.85, 0.75)

local fleetRows = {}
for i = 1, 5 do
    local t = gui.Text.new(0, 0, "")
    t:setColor(0.8, 0.9, 1.0, 1.0)
    fleetPanel:addChild(t)
    fleetRows[i] = t
end

local assignBtn = gui.Button.new(0, 0, 20, 3, "Assign Idle")
assignBtn:setSize(120, 18)
assignBtn:setNormalColor(0.18, 0.56, 0.9, 1.0)
assignBtn:setHoverColor(0.24, 0.7, 1.0, 1.0)
assignBtn:setPressedColor(0.09, 0.34, 0.58, 1.0)
assignBtn:setOnPress(function()
    local pending = rm:getPending()
    if #pending == 0 then
        lastActionMsg = "No pending requests to assign a fleet to."
        return
    end
    local fleet = fm:assignFleet(pending[1].id)
    if fleet then
        lastActionMsg = string.format(
            "Assigned %s to request #%d.", fleet.name, pending[1].id
        )
    else
        lastActionMsg = "No idle fleets available for assignment."
    end
end)

local repairBtn = gui.Button.new(0, 0, 20, 3, "Request Repair")
repairBtn:setSize(120, 18)
repairBtn:setNormalColor(0.86, 0.48, 0.11, 1.0)
repairBtn:setHoverColor(1.0, 0.62, 0.17, 1.0)
repairBtn:setPressedColor(0.56, 0.3, 0.07, 1.0)
repairBtn:setOnPress(function()
    -- Find first non-repairing fleet to send for repair.
    local target = nil
    for _, fleet in pairs(fm.fleets) do
        if fleet.status ~= FleetManager.SHIP_STATUS.REPAIRING then
            target = fleet
            break
        end
    end
    if not target then
        lastActionMsg = "All fleets are already being repaired."
        return
    end
    local req = rm:createRequest({
        type = RequestManager.TYPE.REPAIR,
        notes = "Repair request for " .. target.name,
    })
    -- Direct status mutation for demo (network=nil so cmdFleet is unavailable).
    target.status = FleetManager.SHIP_STATUS.REPAIRING
    target.assignedRequestId = req.id
    rm:assign(req.id, target.id)
    lastActionMsg = string.format(
        "Sent %s for repairs (request #%d).", target.name, req.id
    )
end)

local fleetBtnLayout = gui.HorizontalLayout.new(0, 0, 3, 3)
fleetBtnLayout:addChild(assignBtn)
fleetBtnLayout:addChild(repairBtn)
fleetPanel:addChild(fleetBtnLayout)

-- ---- Request panel ----
local reqPanel = gui.Panel.new(0, 0, 0, 0, "Request Queue")
reqPanel:setBackgroundColor(0.07, 0.09, 0.14, 1.0)
reqPanel:setBorderColor(0.25, 0.45, 0.85, 0.75)

local reqRows = {}
for i = 1, 6 do
    local t = gui.Text.new(0, 0, "")
    t:setColor(0.8, 0.9, 1.0, 1.0)
    reqPanel:addChild(t)
    reqRows[i] = t
end

local newCargoBtn = gui.Button.new(0, 0, 20, 3, "New Cargo Request")
newCargoBtn:setSize(120, 18)
newCargoBtn:setNormalColor(0.12, 0.58, 0.25, 1.0)
newCargoBtn:setHoverColor(0.18, 0.74, 0.34, 1.0)
newCargoBtn:setPressedColor(0.07, 0.35, 0.15, 1.0)
newCargoBtn:setOnPress(function()
    local sources = { "Orion Station", "Delta Base", "Nexus Hub", "Vega Depot" }
    local dests   = { "Cygnus Depot", "Outpost-7", "Alpha Station", "Beta Outpost" }
    local src = sources[math.random(#sources)]
    local dst = dests[math.random(#dests)]
    local req = rm:createRequest({
        type = RequestManager.TYPE.CARGO,
        source = src,
        destination = dst,
        notes = "Auto-generated cargo run",
    })
    lastActionMsg = string.format(
        "Created cargo request #%d: %s -> %s.", req.id, src, dst
    )
end)

local cancelBtn = gui.Button.new(0, 0, 20, 3, "Cancel Pending")
cancelBtn:setSize(120, 18)
cancelBtn:setNormalColor(0.72, 0.16, 0.16, 1.0)
cancelBtn:setHoverColor(0.9, 0.23, 0.23, 1.0)
cancelBtn:setPressedColor(0.42, 0.09, 0.09, 1.0)
cancelBtn:setOnPress(function()
    local pending = rm:getPending()
    if #pending == 0 then
        lastActionMsg = "No pending requests to cancel."
        return
    end
    local req = pending[1]
    rm:cancel(req.id)
    lastActionMsg = string.format(
        "Cancelled request #%d (%s).", req.id, req.type
    )
end)

local reqBtnLayout = gui.HorizontalLayout.new(0, 0, 3, 3)
reqBtnLayout:addChild(newCargoBtn)
reqBtnLayout:addChild(cancelBtn)
reqPanel:addChild(reqBtnLayout)

local function truncateWithEllipsis(s, maxLen)
    if not s or maxLen <= 0 then
        return ""
    end
    if #s <= maxLen then
        return s
    end
    if maxLen <= 1 then
        return "~"
    end
    return s:sub(1, maxLen - 1) .. "~"
end

local function firstRepairCandidate()
    for _, fleet in pairs(fm.fleets) do
        if fleet.status ~= FleetManager.SHIP_STATUS.REPAIRING then
            return fleet
        end
    end
    return nil
end

-- ---- Status bar ----
local statusBarPanel = gui.Panel.new(0, 0, 0, 0, "")
statusBarPanel:setBackgroundColor(0.05, 0.07, 0.11, 1.0)
statusBarPanel:setBorderColor(0.22, 0.38, 0.72, 0.65)

local statusBarText = gui.Text.new(0, 0, "")
statusBarText:setColor(0.45, 1.0, 0.55, 1.0)
statusBarPanel:addChild(statusBarText)

local lastUiScale = 0

local function applyUiScale(uiScale)
    if uiScale == lastUiScale then
        return
    end
    lastUiScale = uiScale

    rootPanel:setTitleScale(uiScale)
    overviewPanel:setTitleScale(uiScale)
    fleetPanel:setTitleScale(uiScale)
    reqPanel:setTitleScale(uiScale)

    overviewFleetText:setScale(uiScale)
    overviewReqText:setScale(uiScale)
    statusBarText:setScale(uiScale)

    for _, t in ipairs(fleetRows) do
        t:setScale(uiScale)
    end
    for _, t in ipairs(reqRows) do
        t:setScale(uiScale)
    end

    assignBtn:setLabelScale(uiScale)
    repairBtn:setLabelScale(uiScale)
    newCargoBtn:setLabelScale(uiScale)
    cancelBtn:setLabelScale(uiScale)
end

-- Assemble root
rootPanel:addChild(overviewPanel)
rootPanel:addChild(fleetPanel)
rootPanel:addChild(reqPanel)
rootPanel:addChild(statusBarPanel)
manager:addComponent(coverPanel)
manager:addComponent(rootPanel)

-- ============================================================================
-- Data refresh — called at the top of every layout frame
-- ============================================================================

local FLEET_STATUS_COLORS = {
    [FleetManager.SHIP_STATUS.IDLE]       = { 0.25, 0.92, 0.38, 1.0 },
    [FleetManager.SHIP_STATUS.IN_TRANSIT] = { 0.95, 0.88, 0.2,  1.0 },
    [FleetManager.SHIP_STATUS.ASSIGNED]   = { 0.25, 0.82, 0.95, 1.0 },
    [FleetManager.SHIP_STATUS.REPAIRING]  = { 0.95, 0.55, 0.12, 1.0 },
    [FleetManager.SHIP_STATUS.DOCKED]     = { 0.4,  0.5,  1.0,  1.0 },
    [FleetManager.SHIP_STATUS.UNKNOWN]    = { 0.5,  0.5,  0.55, 1.0 },
}

local REQ_STATUS_COLORS = {
    [RequestManager.STATUS.PENDING]    = { 0.9,  0.85, 0.25, 1.0 },
    [RequestManager.STATUS.ASSIGNED]   = { 0.25, 0.82, 0.95, 1.0 },
    [RequestManager.STATUS.IN_TRANSIT] = { 0.95, 0.6,  0.18, 1.0 },
}

local function refreshData()
    -- Overview: fleet counts
    local fc = fm:countByStatus()
    local totalF = 0
    for _, v in pairs(fc) do totalF = totalF + v end
    overviewFleetText:setText(string.format(
        "Fleets: %d total   Idle: %d   Active: %d   Repairing: %d   Docked: %d",
        totalF,
        fc[FleetManager.SHIP_STATUS.IDLE]       or 0,
        (fc[FleetManager.SHIP_STATUS.ASSIGNED]  or 0) + (fc[FleetManager.SHIP_STATUS.IN_TRANSIT] or 0),
        fc[FleetManager.SHIP_STATUS.REPAIRING]  or 0,
        fc[FleetManager.SHIP_STATUS.DOCKED]     or 0
    ))

    -- Overview: request counts
    local rc = rm:countByStatus()
    overviewReqText:setText(string.format(
        "Requests: %d Pending   %d Active   %d Complete   %d Failed",
        rc[RequestManager.STATUS.PENDING]    or 0,
        (rc[RequestManager.STATUS.ASSIGNED]  or 0) + (rc[RequestManager.STATUS.IN_TRANSIT] or 0),
        rc[RequestManager.STATUS.COMPLETE]   or 0,
        rc[RequestManager.STATUS.FAILED]     or 0
    ))

    -- Fleet rows
    local fleets = fm:getFleetList()
    for i = 1, #fleetRows do
        local f = fleets[i]
        if f then
            local ships = f.members and #f.members or 0
            local reqTag = f.assignedRequestId
                and string.format(" [Req#%d]", f.assignedRequestId)
                or ""
            fleetRows[i]:setText(string.format(
                "%-14s  %-11s  %d ship(s)%s",
                f.name, f.status, ships, reqTag
            ))
            local col = FLEET_STATUS_COLORS[f.status] or FLEET_STATUS_COLORS[FleetManager.SHIP_STATUS.UNKNOWN]
            fleetRows[i]:setColor(col[1], col[2], col[3], col[4])
        else
            fleetRows[i]:setText("")
        end
    end

    -- Request rows (active first, then pending, newest first)
    local active  = rm:getActive()
    local pending = rm:getPending()
    local allReqs = {}
    for _, r in ipairs(active)  do table.insert(allReqs, r) end
    for _, r in ipairs(pending) do table.insert(allReqs, r) end

    for i = 1, #reqRows do
        local req = allReqs[i]
        if req then
            local src = req.source      or "—"
            local dst = req.destination or "—"
            -- Truncate long names so the row fits in half the screen
            if #src > 12 then src = src:sub(1, 11) .. "~" end
            if #dst > 12 then dst = dst:sub(1, 11) .. "~" end
            reqRows[i]:setText(string.format(
                "#%-3d %-8s %-10s %s->%s",
                req.id, req.type, req.status, src, dst
            ))
            local col = REQ_STATUS_COLORS[req.status] or { 0.8, 0.9, 1.0, 1.0 }
            reqRows[i]:setColor(col[1], col[2], col[3], col[4])
        else
            reqRows[i]:setText("")
        end
    end

    -- Keep control states in sync with available actions.
    local idleCount = fm:getIdleCount()
    local canAssign = (#pending > 0) and (idleCount > 0)
    local canRepair = firstRepairCandidate() ~= nil
    local canCancel = #pending > 0

    assignBtn:setEnabled(canAssign)
    repairBtn:setEnabled(canRepair)
    cancelBtn:setEnabled(canCancel)

    assignBtn:setLabel(string.format("Assign Idle (%d)", idleCount))
    repairBtn:setLabel("Request Repair")
    cancelBtn:setLabel(string.format("Cancel Pending (%d)", #pending))

    -- Status bar
    statusBarText:setText(lastActionMsg)
end

-- ============================================================================
-- Layout callback — positions every component each frame
-- ============================================================================

manager:setLayoutCallback(function(_, w, h)
    refreshData()

    local uiScale = math.max(1, math.floor(math.min(w, h) / 360))
    applyUiScale(uiScale)

    -- charH: approximate pixel height of one line of text at the current scale.
    local charH      = uiScale * 9
    local pad        = math.max(3, uiScale * 3)
    -- titlePad: vertical space consumed by a panel's own title row (text + gap below).
    local titlePad   = charH + pad
    local sectionGap = math.max(3, uiScale * 3)
    -- rowH: step between successive data rows (text height + inter-row breathing room).
    local rowH       = charH + math.max(2, uiScale * 2)
    -- btnH: button tall enough to visually contain text with top/bottom padding.
    local btnH       = math.max(charH + 4, uiScale * 13)

    -- Full-canvas cover to hide terminal text layer.
    coverPanel:setPosition(0, 0)
    coverPanel:setSize(w, h)

    -- Root
    rootPanel:setPosition(pad, pad)
    rootPanel:setSize(w - (pad * 2), h - (pad * 2))

    local innerX = rootPanel.x + pad
    local innerW = rootPanel.width - (pad * 2)
    local innerY = rootPanel.y + titlePad  -- below root panel title

    -- Overview strip (top): title + 2 data rows + bottom padding.
    local overviewH = titlePad + rowH * 2 + pad
    overviewPanel:setPosition(innerX, innerY)
    overviewPanel:setSize(innerW, overviewH)
    -- Position text rows below the overview panel's own title.
    overviewFleetText:setPosition(innerX + pad, innerY + titlePad)
    overviewReqText:setPosition(innerX + pad, innerY + titlePad + rowH)

    -- Status bar (bottom)
    local statusBarH = math.max(charH + pad * 2, uiScale * 14)
    local statusBarY = rootPanel.y + rootPanel.height - statusBarH - 1
    statusBarPanel:setPosition(innerX, statusBarY)
    statusBarPanel:setSize(innerW, statusBarH)
    statusBarText:setPosition(innerX + pad, statusBarY + pad)
    statusBarText:setText(truncateWithEllipsis(lastActionMsg, math.max(8, math.floor(innerW / uiScale) - 4)))

    -- Middle section: fleets (left) | requests (right)
    local midY = innerY + overviewH + sectionGap
    local midH = statusBarY - midY - sectionGap
    local halfW = math.floor((innerW - sectionGap) / 2)

    local btnW = math.max(48, math.floor((halfW - pad * 2 - sectionGap) / 2))
    assignBtn:setSize(btnW, btnH)
    repairBtn:setSize(btnW, btnH)
    newCargoBtn:setSize(btnW, btnH)
    cancelBtn:setSize(btnW, btnH)

    -- Fleet panel (left half)
    fleetPanel:setPosition(innerX, midY)
    fleetPanel:setSize(halfW, midH)

    -- Start rows below the fleet panel's title.
    for i, row in ipairs(fleetRows) do
        row:setPosition(innerX + pad, midY + titlePad + (i - 1) * rowH)
    end

    fleetBtnLayout:setPosition(innerX + pad, midY + midH - btnH - pad)
    fleetBtnLayout:recalculateLayout()

    -- Request panel (right half)
    local reqX = innerX + halfW + sectionGap
    local reqW = innerW - halfW - sectionGap
    reqPanel:setPosition(reqX, midY)
    reqPanel:setSize(reqW, midH)

    -- Start rows below the request panel's title.
    for i, row in ipairs(reqRows) do
        row:setPosition(reqX + pad, midY + titlePad + (i - 1) * rowH)
    end

    reqBtnLayout:setPosition(reqX + pad, midY + midH - btnH - pad)
    reqBtnLayout:recalculateLayout()
end)

-- Run indefinitely (until the game terminates the script).
-- The 15-minute soft limit is intentionally removed because frame count is no
-- longer a reliable proxy for wall-clock time in the event-driven run loop.
manager:run()
