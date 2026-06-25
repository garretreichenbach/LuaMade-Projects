-- test/sim.lua
-- Offline simulation of the CargoControl master-side modules.
-- Stubs the LuaMade globals (json, fs, util, console, peripheral) and drives a
-- full delivery cycle through protocol + request_manager + fleet_manager.
-- Run from the resource_manager dir:  lua test/sim.lua

-- ----------------------------------------------------------------------------
-- Minimal Lua-literal "JSON" (round-trip faithful for our message tables)
-- ----------------------------------------------------------------------------
local function serialize(v)
    local t = type(v)
    if t == "number" or t == "boolean" then return tostring(v)
    elseif t == "string" then return string.format("%q", v)
    elseif t == "table" then
        local parts = {}
        for k, val in pairs(v) do
            local key = type(k) == "number" and ("[" .. k .. "]") or ("[" .. string.format("%q", k) .. "]")
            parts[#parts + 1] = key .. "=" .. serialize(val)
        end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    return "nil"
end

json = {
    encode = function(v) return serialize(v) end,
    decode = function(s) return load("return " .. s)() end,
    null = {},
}

-- ----------------------------------------------------------------------------
-- fs / util / console stubs
-- ----------------------------------------------------------------------------
local FILES = {}
fs = {
    exists = function(p) return FILES[p] ~= nil end,
    read = function(p) return FILES[p] end,
    write = function(p, c) FILES[p] = c; return true end,
    makeDir = function() return true end,
    delete = function(p) FILES[p] = nil end,
    list = function() return {} end,
    isDir = function() return false end,
}

local clock = 1000
util = {
    now = function() clock = clock + 100; return clock end,
    sleep = function() end,
}

console = { print = function(...) print("   ·", ...) end }
print2 = print

-- ----------------------------------------------------------------------------
-- Fake network (shared bus between master and simulated nodes)
-- ----------------------------------------------------------------------------
local function makeNet()
    local inbox, outbox = {}, {}
    return {
        _inbox = inbox, _outbox = outbox,
        setHostname = function() end,
        send = function(host, proto, content)
            outbox[#outbox + 1] = { host = host, proto = proto, content = content }
        end,
        broadcast = function(proto, content)
            outbox[#outbox + 1] = { host = "*", proto = proto, content = content }
        end,
        hasMessage = function(proto)
            for _, m in ipairs(inbox) do if m.proto == proto then return true end end
            return false
        end,
        receive = function(proto)
            for i, m in ipairs(inbox) do
                if m.proto == proto then
                    table.remove(inbox, i)
                    return { getContent = function() return m.content end,
                             getSender = function() return m.sender end }
                end
            end
            return nil
        end,
    }
end

-- ----------------------------------------------------------------------------
-- Load modules under test
-- ----------------------------------------------------------------------------
package.loaded.protocol = dofile("protocol.lua")
local Protocol       = package.loaded.protocol
local RequestManager = dofile("request_manager.lua")
local FleetManager   = dofile("fleet_manager.lua")

-- ----------------------------------------------------------------------------
-- Test assertions
-- ----------------------------------------------------------------------------
local failures = 0
local function check(cond, label)
    if cond then
        print("PASS  " .. label)
    else
        print("FAIL  " .. label)
        failures = failures + 1
    end
end

local function push(net, msg)
    msg.v = Protocol.VERSION
    net._inbox[#net._inbox + 1] = { proto = Protocol.MAILBOX, content = Protocol.encode(msg) }
end

-- ----------------------------------------------------------------------------
-- Scenario
-- ----------------------------------------------------------------------------
print("== CargoControl master simulation ==")

local net = makeNet()
local cfg = { hostname = "cargo-master", staleTimeoutSec = 9999, automationEnabled = false }
local rm = RequestManager.new(50)
local fm = FleetManager.new(net, rm, cfg)

-- 1. Nodes announce themselves.
push(net, { t = Protocol.MSG.ANNOUNCE, role = "ship", host = "ship-1",
            name = "Hauler-1", entityId = 5001, sector = { x = 2, y = 2, z = 0 } })
push(net, { t = Protocol.MSG.ANNOUNCE, role = "station", host = "dock-src",
            name = "Ore Dock", dockRole = "SOURCE", entityId = 6001, sector = { x = 5, y = 3, z = -1 },
            loadDockWorld = { x = 10, y = 11, z = 12 } })
push(net, { t = Protocol.MSG.ANNOUNCE, role = "station", host = "dock-dst",
            name = "Hub Dock", dockRole = "DEST", entityId = 6002, sector = { x = 2, y = 2, z = 0 },
            unloadDockWorld = { x = 20, y = 21, z = 22 } })
fm:pump()

check(fm.ships["ship-1"] ~= nil, "ship registered on announce")
check(#fm:getSources() == 1, "one SOURCE dock discovered")
check(#fm:getDestinations() == 1, "one DEST dock discovered")
check(fm:getIdleCount() == 1, "one idle ship available")

-- Master should have sent a WELCOME to each node.
local welcomes = 0
for _, m in ipairs(net._outbox) do
    local d = Protocol.decode(m.content)
    if d.t == Protocol.MSG.WELCOME then welcomes = welcomes + 1 end
end
check(welcomes == 3, "master welcomed all three nodes")

-- 2. Create a delivery request between the two docks.
local req = rm:createRequest({
    source = "Ore Dock", sourceHost = "dock-src",
    destination = "Hub Dock", destHost = "dock-dst",
})
check(req and req.status == "PENDING", "request created PENDING")

-- 3. Assign it -> ship dispatched with an ORDER.
for k in pairs(net._outbox) do net._outbox[k] = nil end
local ship = fm:assignFleet(req.id)
check(ship ~= nil and ship.host == "ship-1", "request assigned to idle ship")
check(rm:get(req.id).status == "ASSIGNED", "request marked ASSIGNED")
check(rm:get(req.id).shipHost == "ship-1", "request records ship host")

local order = nil
for _, m in ipairs(net._outbox) do
    local d = Protocol.decode(m.content)
    if d.t == Protocol.MSG.ORDER then order = d end
end
check(order ~= nil, "ORDER dispatched to ship")
check(order and order.pickup.entityId == 6001, "order carries pickup entityId")
check(order and order.dropoff.sector.x == 2, "order carries dropoff sector")
check(order and order.pickup.dockPos and order.pickup.dockPos.x == 10,
      "order carries pickup dock world position")
check(order and order.dropoff.dockPos and order.dropoff.dockPos.z == 22,
      "order carries dropoff dock world position")

-- 4. Ship acknowledges, then walks through the delivery stages.
push(net, { t = Protocol.MSG.ORDER_ACK, host = "ship-1", requestId = req.id, accept = true })
fm:pump()

local function progress(stage, vol)
    push(net, { t = Protocol.MSG.PROGRESS, host = "ship-1", requestId = req.id,
                stage = stage, sector = { x = 5, y = 3, z = -1 }, volume = vol or 0 })
    fm:pump()
end

progress(Protocol.STAGE.EN_ROUTE_PICKUP, 0)
check(fm.ships["ship-1"].status == "IN_TRANSIT", "ship IN_TRANSIT en route to pickup")

progress(Protocol.STAGE.LOADING, 0)
check(rm:get(req.id).status == "PICKUP", "request PICKUP while loading")
check(fm.ships["ship-1"].status == "LOADING", "ship status LOADING")

progress(Protocol.STAGE.EN_ROUTE_DROPOFF, 500)
check(rm:get(req.id).status == "DELIVERING", "request DELIVERING en route to dropoff")

progress(Protocol.STAGE.UNLOADING, 500)
check(rm:get(req.id).status == "DELIVERING", "request stays DELIVERING while unloading")
check(fm.ships["ship-1"].status == "UNLOADING", "ship status UNLOADING")

progress(Protocol.STAGE.DONE, 0)
check(rm:get(req.id).status == "COMPLETE", "request COMPLETE on DONE")
check(fm.ships["ship-1"].requestId == nil, "ship released after completion")
check(fm:getIdleCount() == 1, "ship idle again")

-- 5. Failure path on a fresh request.
local req2 = rm:createRequest({ source = "Ore Dock", sourceHost = "dock-src",
                                destination = "Hub Dock", destHost = "dock-dst" })
fm:assignFleet(req2.id)
push(net, { t = Protocol.MSG.PROGRESS, host = "ship-1", requestId = req2.id,
            stage = Protocol.STAGE.FAILED, reason = "could not dock" })
fm:pump()
check(rm:get(req2.id).status == "FAILED", "request FAILED on ship failure")
check(fm.ships["ship-1"].requestId == nil, "ship freed after failure")

-- 6. Automation auto-assigns pending requests.
cfg.automationEnabled = true
local req3 = rm:createRequest({ source = "Ore Dock", sourceHost = "dock-src",
                                destination = "Hub Dock", destHost = "dock-dst" })
-- Mimic the master loop's automation step.
if cfg.automationEnabled and fm:getIdleCount() > 0 then
    for _, p in ipairs(rm:getPending()) do fm:assignFleet(p.id) end
end
check(rm:get(req3.id).status == "ASSIGNED", "automation assigned pending request")

print("== done ==")
if failures > 0 then
    print(failures .. " FAILURE(S)")
    os.exit(1)
else
    print("ALL CHECKS PASSED")
end
