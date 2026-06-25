-- /lib/gui.lua
-- ResourceManager POC Dashboard
-- Uses the built-in LuaMade GUI library for a responsive dashboard.

local RMGui = {}

-- ============================================================================
-- Color palette
-- ============================================================================

local COLORS = {
    bg          = { 0.03, 0.04, 0.07, 1.0 },
    panelBg     = { 0.07, 0.09, 0.14, 1.0 },
    panelBorder = { 0.25, 0.45, 0.85, 0.75 },
    rootBorder  = { 0.3, 0.55, 0.95, 0.9 },
    rootBg      = { 0.04, 0.06, 0.11, 1.0 },
    text        = { 0.65, 0.82, 1.0, 1.0 },
    textBright  = { 0.8, 0.9, 1.0, 1.0 },
    statusGreen = { 0.45, 1.0, 0.55, 1.0 },
    btnGreen    = { 0.12, 0.58, 0.25, 1.0 },
    btnGreenH   = { 0.18, 0.74, 0.34, 1.0 },
    btnGreenP   = { 0.07, 0.35, 0.15, 1.0 },
    btnBlue     = { 0.18, 0.56, 0.9, 1.0 },
    btnBlueH    = { 0.24, 0.7, 1.0, 1.0 },
    btnBlueP    = { 0.09, 0.34, 0.58, 1.0 },
    btnOrange   = { 0.86, 0.48, 0.11, 1.0 },
    btnOrangeH  = { 1.0, 0.62, 0.17, 1.0 },
    btnOrangeP  = { 0.56, 0.3, 0.07, 1.0 },
    btnRed      = { 0.72, 0.16, 0.16, 1.0 },
    btnRedH     = { 0.9, 0.23, 0.23, 1.0 },
    btnRedP     = { 0.42, 0.09, 0.09, 1.0 },
}

local FLEET_STATUS_COLORS = {
    IDLE       = { 0.25, 0.92, 0.38, 1.0 },
    ASSIGNED   = { 0.25, 0.82, 0.95, 1.0 },
    IN_TRANSIT = { 0.95, 0.88, 0.2, 1.0 },
    LOADING    = { 0.95, 0.55, 0.12, 1.0 },
    UNLOADING  = { 0.95, 0.55, 0.12, 1.0 },
    DOCKED     = { 0.4, 0.5, 1.0, 1.0 },
    UNKNOWN    = { 0.5, 0.5, 0.55, 1.0 },
}

local REQ_STATUS_COLORS = {
    PENDING    = { 0.9, 0.85, 0.25, 1.0 },
    ASSIGNED   = { 0.25, 0.82, 0.95, 1.0 },
    PICKUP     = { 0.95, 0.55, 0.12, 1.0 },
    DELIVERING = { 0.95, 0.88, 0.2, 1.0 },
}

-- ============================================================================
-- Helper
-- ============================================================================

local function truncate(s, maxLen)
    if not s or maxLen <= 0 then return "" end
    if #s <= maxLen then return s end
    if maxLen <= 1 then return "~" end
    return s:sub(1, maxLen - 1) .. "~"
end

-- ============================================================================
-- Dashboard builder
-- ============================================================================

-- Creates and returns the GUI manager. Call manager:run() to start.
-- rm: RequestManager instance
-- fm: FleetManager instance
-- cfg: config table
-- stations: stations table
-- homebase: homebase table
-- callbacks: { onPump, onToggleAutomation, onNewRequest, onAssign, onDiscover, onCancel }
function RMGui.createDashboard(rm, fm, cfg, stations, homebase, callbacks)
    local manager = GUI.GUIManager.new()
    manager:setBackgroundColor(COLORS.bg[1], COLORS.bg[2], COLORS.bg[3], COLORS.bg[4])
    manager:setBorderColor(COLORS.rootBorder[1], COLORS.rootBorder[2], COLORS.rootBorder[3], COLORS.rootBorder[4])

    local lastActionMsg = "Ready. Use the controls below to manage deliveries."

    -- ---- Cover panel (masks terminal text) ----
    local coverPanel = GUI.Panel.new(0, 0, 0, 0, "")
    coverPanel:setLayer("Background")
    coverPanel:setBackgroundColor(COLORS.bg[1], COLORS.bg[2], COLORS.bg[3], COLORS.bg[4])
    coverPanel:setBorderColor(0, 0, 0, 0)

    -- ---- Root panel ----
    local rootPanel = GUI.Panel.new(0, 0, 0, 0, "ResourceManager")
    rootPanel:setBackgroundColor(COLORS.rootBg[1], COLORS.rootBg[2], COLORS.rootBg[3], COLORS.rootBg[4])
    rootPanel:setBorderColor(COLORS.rootBorder[1], COLORS.rootBorder[2], COLORS.rootBorder[3], COLORS.rootBorder[4])

    -- ---- Overview panel (top) ----
    local overviewPanel = GUI.Panel.new(0, 0, 0, 0, "Overview")
    overviewPanel:setBackgroundColor(COLORS.panelBg[1], COLORS.panelBg[2], COLORS.panelBg[3], COLORS.panelBg[4])
    overviewPanel:setBorderColor(COLORS.panelBorder[1], COLORS.panelBorder[2], COLORS.panelBorder[3], COLORS.panelBorder[4])

    local overviewFleetText = GUI.Text.new(0, 0, "")
    overviewFleetText:setColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], COLORS.text[4])
    local overviewReqText = GUI.Text.new(0, 0, "")
    overviewReqText:setColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], COLORS.text[4])
    local overviewAutoText = GUI.Text.new(0, 0, "")
    overviewAutoText:setColor(COLORS.text[1], COLORS.text[2], COLORS.text[3], COLORS.text[4])

    overviewPanel:addChild(overviewFleetText)
    overviewPanel:addChild(overviewReqText)
    overviewPanel:addChild(overviewAutoText)

    -- ---- Stations panel (left) ----
    local stationsPanel = GUI.Panel.new(0, 0, 0, 0, "Docks")
    stationsPanel:setBackgroundColor(COLORS.panelBg[1], COLORS.panelBg[2], COLORS.panelBg[3], COLORS.panelBg[4])
    stationsPanel:setBorderColor(COLORS.panelBorder[1], COLORS.panelBorder[2], COLORS.panelBorder[3], COLORS.panelBorder[4])

    local stationRows = {}
    for i = 1, 5 do
        local t = GUI.Text.new(0, 0, "")
        t:setColor(COLORS.textBright[1], COLORS.textBright[2], COLORS.textBright[3], COLORS.textBright[4])
        stationsPanel:addChild(t)
        stationRows[i] = t
    end

    -- ---- Fleets panel (right) ----
    local fleetPanel = GUI.Panel.new(0, 0, 0, 0, "Cargo Ships")
    fleetPanel:setBackgroundColor(COLORS.panelBg[1], COLORS.panelBg[2], COLORS.panelBg[3], COLORS.panelBg[4])
    fleetPanel:setBorderColor(COLORS.panelBorder[1], COLORS.panelBorder[2], COLORS.panelBorder[3], COLORS.panelBorder[4])

    local fleetRows = {}
    for i = 1, 5 do
        local t = GUI.Text.new(0, 0, "")
        t:setColor(COLORS.textBright[1], COLORS.textBright[2], COLORS.textBright[3], COLORS.textBright[4])
        fleetPanel:addChild(t)
        fleetRows[i] = t
    end

    -- ---- Request queue panel (bottom-center) ----
    local reqPanel = GUI.Panel.new(0, 0, 0, 0, "Delivery Queue")
    reqPanel:setBackgroundColor(COLORS.panelBg[1], COLORS.panelBg[2], COLORS.panelBg[3], COLORS.panelBg[4])
    reqPanel:setBorderColor(COLORS.panelBorder[1], COLORS.panelBorder[2], COLORS.panelBorder[3], COLORS.panelBorder[4])

    local reqRows = {}
    for i = 1, 6 do
        local t = GUI.Text.new(0, 0, "")
        t:setColor(COLORS.textBright[1], COLORS.textBright[2], COLORS.textBright[3], COLORS.textBright[4])
        reqPanel:addChild(t)
        reqRows[i] = t
    end

    -- ---- Buttons ----

    -- Toggle automation
    local autoBtn = GUI.Button.new(0, 0, 120, 18, "Automation: OFF", function()
        if callbacks.onToggleAutomation then
            callbacks.onToggleAutomation()
        end
        local state = cfg.automationEnabled and "ON" or "OFF"
        lastActionMsg = "Automation toggled: " .. state
    end)
    autoBtn:setNormalColor(COLORS.btnOrange[1], COLORS.btnOrange[2], COLORS.btnOrange[3], COLORS.btnOrange[4])
    autoBtn:setHoverColor(COLORS.btnOrangeH[1], COLORS.btnOrangeH[2], COLORS.btnOrangeH[3], COLORS.btnOrangeH[4])
    autoBtn:setPressedColor(COLORS.btnOrangeP[1], COLORS.btnOrangeP[2], COLORS.btnOrangeP[3], COLORS.btnOrangeP[4])

    -- New request
    local newReqBtn = GUI.Button.new(0, 0, 120, 18, "New Request", function()
        if callbacks.onNewRequest then
            local req, err = callbacks.onNewRequest()
            if req then
                lastActionMsg = string.format("Created request #%d: %s -> %s",
                    req.id, req.source or "?", req.destination or "?")
            else
                lastActionMsg = err or "No docks available for a new request."
            end
        end
    end)
    newReqBtn:setNormalColor(COLORS.btnGreen[1], COLORS.btnGreen[2], COLORS.btnGreen[3], COLORS.btnGreen[4])
    newReqBtn:setHoverColor(COLORS.btnGreenH[1], COLORS.btnGreenH[2], COLORS.btnGreenH[3], COLORS.btnGreenH[4])
    newReqBtn:setPressedColor(COLORS.btnGreenP[1], COLORS.btnGreenP[2], COLORS.btnGreenP[3], COLORS.btnGreenP[4])

    -- Assign fleet
    local assignBtn = GUI.Button.new(0, 0, 120, 18, "Assign Fleet", function()
        if callbacks.onAssign then
            local fleet, req = callbacks.onAssign()
            if fleet then
                lastActionMsg = string.format("Assigned %s to request #%d.", fleet.name or fleet.host, req.id)
            else
                lastActionMsg = "No idle ships, pending requests, or routable docks."
            end
        end
    end)
    assignBtn:setNormalColor(COLORS.btnBlue[1], COLORS.btnBlue[2], COLORS.btnBlue[3], COLORS.btnBlue[4])
    assignBtn:setHoverColor(COLORS.btnBlueH[1], COLORS.btnBlueH[2], COLORS.btnBlueH[3], COLORS.btnBlueH[4])
    assignBtn:setPressedColor(COLORS.btnBlueP[1], COLORS.btnBlueP[2], COLORS.btnBlueP[3], COLORS.btnBlueP[4])

    -- Discover (broadcast a network ping to re-register ships and docks)
    local discoverBtn = GUI.Button.new(0, 0, 120, 18, "Discover Nodes", function()
        if callbacks.onDiscover then
            callbacks.onDiscover()
            lastActionMsg = "Broadcasting discovery ping to ships and docks..."
        end
    end)
    discoverBtn:setNormalColor(COLORS.btnOrange[1], COLORS.btnOrange[2], COLORS.btnOrange[3], COLORS.btnOrange[4])
    discoverBtn:setHoverColor(COLORS.btnOrangeH[1], COLORS.btnOrangeH[2], COLORS.btnOrangeH[3], COLORS.btnOrangeH[4])
    discoverBtn:setPressedColor(COLORS.btnOrangeP[1], COLORS.btnOrangeP[2], COLORS.btnOrangeP[3], COLORS.btnOrangeP[4])

    -- Cancel pending
    local cancelBtn = GUI.Button.new(0, 0, 120, 18, "Cancel Pending", function()
        if callbacks.onCancel then
            local req = callbacks.onCancel()
            if req then
                lastActionMsg = string.format("Cancelled request #%d.", req.id)
            else
                lastActionMsg = "No pending requests to cancel."
            end
        end
    end)
    cancelBtn:setNormalColor(COLORS.btnRed[1], COLORS.btnRed[2], COLORS.btnRed[3], COLORS.btnRed[4])
    cancelBtn:setHoverColor(COLORS.btnRedH[1], COLORS.btnRedH[2], COLORS.btnRedH[3], COLORS.btnRedH[4])
    cancelBtn:setPressedColor(COLORS.btnRedP[1], COLORS.btnRedP[2], COLORS.btnRedP[3], COLORS.btnRedP[4])

    -- Button layouts
    local topBtnLayout = GUI.HorizontalLayout.new(0, 0, 18, 4)
    topBtnLayout:addChild(autoBtn)
    topBtnLayout:addChild(newReqBtn)

    local bottomBtnLayout = GUI.HorizontalLayout.new(0, 0, 18, 4)
    bottomBtnLayout:addChild(assignBtn)
    bottomBtnLayout:addChild(discoverBtn)
    bottomBtnLayout:addChild(cancelBtn)

    -- ---- Status bar ----
    local statusBarPanel = GUI.Panel.new(0, 0, 0, 0, "")
    statusBarPanel:setBackgroundColor(0.05, 0.07, 0.11, 1.0)
    statusBarPanel:setBorderColor(0.22, 0.38, 0.72, 0.65)

    local statusBarText = GUI.Text.new(0, 0, "")
    statusBarText:setColor(COLORS.statusGreen[1], COLORS.statusGreen[2], COLORS.statusGreen[3], COLORS.statusGreen[4])
    statusBarPanel:addChild(statusBarText)

    -- ---- Assemble ----
    rootPanel:addChild(overviewPanel)
    rootPanel:addChild(stationsPanel)
    rootPanel:addChild(fleetPanel)
    rootPanel:addChild(reqPanel)
    rootPanel:addChild(topBtnLayout)
    rootPanel:addChild(bottomBtnLayout)
    rootPanel:addChild(statusBarPanel)

    manager:addComponent(coverPanel)
    manager:addComponent(rootPanel)

    -- ============================================================================
    -- Data refresh
    -- ============================================================================

    -- Formats a sector table { x, y, z } as "x:y:z", or "?" when unknown.
    local function fmtSector(s)
        if type(s) == "table" and s.x ~= nil then
            return string.format("%d:%d:%d", s.x, s.y, s.z)
        elseif type(s) == "string" then
            return s
        end
        return "?"
    end

    local function refreshData()
        -- Drain the network and run coordination logic before drawing.
        if callbacks.onPump then
            pcall(callbacks.onPump)
        end

        -- Overview
        local fc = fm:countByStatus()
        local totalF = 0
        for _, v in pairs(fc) do totalF = totalF + v end
        overviewFleetText:setText(string.format(
            "Ships: %d online   Idle: %d   Active: %d   Docks: %d",
            totalF,
            fm:getIdleCount(),
            (fc.ASSIGNED or 0) + (fc.IN_TRANSIT or 0) + (fc.LOADING or 0) + (fc.UNLOADING or 0),
            #fm:getStationList()
        ))

        local rc = rm:countByStatus()
        overviewReqText:setText(string.format(
            "Requests: %d Pending   %d Active   %d Complete   %d Failed",
            rc.PENDING or 0,
            (rc.ASSIGNED or 0) + (rc.PICKUP or 0) + (rc.DELIVERING or 0),
            rc.COMPLETE or 0,
            rc.FAILED or 0
        ))

        local autoState = cfg.automationEnabled and "ON" or "OFF"
        local net = (fm.net ~= nil) and "online" or "OFFLINE"
        overviewAutoText:setText("Automation: " .. autoState .. "   Network: " .. net
            .. "   Host: " .. (cfg.hostname or "?"))
        autoBtn:setLabel("Automation: " .. autoState)

        -- Docks (live registered stations)
        local stationList = fm:getStationList()
        for i = 1, #stationRows do
            local st = stationList[i]
            if st then
                local occ = st.occupied and "BUSY" or "free"
                stationRows[i]:setText(string.format("%-14s %-6s %-9s %s",
                    truncate(st.name or st.host, 14), st.dockRole or "?", fmtSector(st.sector), occ))
            else
                stationRows[i]:setText("")
            end
        end

        -- Ships (live registered cargo ships)
        local fleets = fm:getFleetList()
        for i = 1, #fleetRows do
            local f = fleets[i]
            if f then
                local reqTag = f.requestId and string.format(" [#%s]", tostring(f.requestId)) or ""
                fleetRows[i]:setText(string.format(
                    "%-14s %-11s %s%s",
                    truncate(f.name or f.host, 14), f.status or "?", fmtSector(f.sector), reqTag
                ))
                local col = FLEET_STATUS_COLORS[f.status] or FLEET_STATUS_COLORS.UNKNOWN
                fleetRows[i]:setColor(col[1], col[2], col[3], col[4])
            else
                fleetRows[i]:setText("")
            end
        end

        -- Request rows
        local active = rm:getActive()
        local pending = rm:getPending()
        local allReqs = {}
        for _, r in ipairs(active) do table.insert(allReqs, r) end
        for _, r in ipairs(pending) do table.insert(allReqs, r) end

        for i = 1, #reqRows do
            local req = allReqs[i]
            if req then
                local src = truncate(req.source or "-", 12)
                local dst = truncate(req.destination or "-", 12)
                reqRows[i]:setText(string.format(
                    "#%-3d %-10s %s -> %s",
                    req.id, req.status, src, dst
                ))
                local col = REQ_STATUS_COLORS[req.status] or { 0.8, 0.9, 1.0, 1.0 }
                reqRows[i]:setColor(col[1], col[2], col[3], col[4])
            else
                reqRows[i]:setText("")
            end
        end

        -- Button states
        local idleCount = fm:getIdleCount()
        local canAssign = (#pending > 0) and (idleCount > 0)
        assignBtn:setEnabled(canAssign)
        assignBtn:setLabel(string.format("Assign Ship (%d)", idleCount))
        cancelBtn:setEnabled(#pending > 0)
        cancelBtn:setLabel(string.format("Cancel Pending (%d)", #pending))

        -- Status bar
        statusBarText:setText(lastActionMsg)
    end

    -- ============================================================================
    -- Layout callback
    -- ============================================================================

    manager:setLayoutCallback(function(_, w, h)
        refreshData()

        local uiScale = math.max(1, math.floor(math.min(w, h) / 360))
        local charH = uiScale * 9
        local pad = math.max(3, uiScale * 3)
        local titlePad = charH + pad
        local sectionGap = math.max(3, uiScale * 3)
        local rowH = charH + math.max(2, uiScale * 2)
        local btnH = math.max(charH + 4, uiScale * 13)

        -- Cover
        coverPanel:setPosition(0, 0)
        coverPanel:setSize(w, h)

        -- Root
        rootPanel:setPosition(pad, pad)
        rootPanel:setSize(w - pad * 2, h - pad * 2)

        local innerX = rootPanel.x + pad
        local innerW = rootPanel.width - pad * 2
        local innerY = rootPanel.y + titlePad

        -- Overview strip (3 rows of text)
        local overviewH = titlePad + rowH * 3 + pad
        overviewPanel:setPosition(innerX, innerY)
        overviewPanel:setSize(innerW, overviewH)
        overviewFleetText:setPosition(innerX + pad, innerY + titlePad)
        overviewReqText:setPosition(innerX + pad, innerY + titlePad + rowH)
        overviewAutoText:setPosition(innerX + pad, innerY + titlePad + rowH * 2)

        -- Status bar (bottom)
        local statusBarH = math.max(charH + pad * 2, uiScale * 14)
        local statusBarY = rootPanel.y + rootPanel.height - statusBarH - 1
        statusBarPanel:setPosition(innerX, statusBarY)
        statusBarPanel:setSize(innerW, statusBarH)
        statusBarText:setPosition(innerX + pad, statusBarY + pad)

        -- Button rows above status bar
        local btnW = math.max(48, math.floor((innerW - pad * 2 - sectionGap * 2) / 3))
        autoBtn:setSize(btnW, btnH)
        newReqBtn:setSize(btnW, btnH)
        assignBtn:setSize(btnW, btnH)
        discoverBtn:setSize(btnW, btnH)
        cancelBtn:setSize(btnW, btnH)

        local btnRowY2 = statusBarY - btnH - sectionGap
        bottomBtnLayout:setPosition(innerX + pad, btnRowY2)
        bottomBtnLayout:recalculateLayout()

        local btnRowY1 = btnRowY2 - btnH - sectionGap
        topBtnLayout:setPosition(innerX + pad, btnRowY1)
        topBtnLayout:recalculateLayout()

        -- Middle section: stations (left) | fleets (right)
        local midY = innerY + overviewH + sectionGap
        local midBottomY = btnRowY1 - sectionGap

        -- Top half of middle: stations + fleets side by side
        local midTopH = math.floor((midBottomY - midY - sectionGap) * 0.5)
        local halfW = math.floor((innerW - sectionGap) / 2)

        -- Stations (left)
        stationsPanel:setPosition(innerX, midY)
        stationsPanel:setSize(halfW, midTopH)
        for i, row in ipairs(stationRows) do
            row:setPosition(innerX + pad, midY + titlePad + (i - 1) * rowH)
        end

        -- Fleets (right)
        local fleetX = innerX + halfW + sectionGap
        fleetPanel:setPosition(fleetX, midY)
        fleetPanel:setSize(innerW - halfW - sectionGap, midTopH)
        for i, row in ipairs(fleetRows) do
            row:setPosition(fleetX + pad, midY + titlePad + (i - 1) * rowH)
        end

        -- Request queue (full width, below stations/fleets)
        local reqY = midY + midTopH + sectionGap
        local reqH = midBottomY - reqY
        reqPanel:setPosition(innerX, reqY)
        reqPanel:setSize(innerW, reqH)
        for i, row in ipairs(reqRows) do
            row:setPosition(innerX + pad, reqY + titlePad + (i - 1) * rowH)
        end
    end)

    return manager
end

return RMGui
