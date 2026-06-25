-- test/install_test.lua
-- Drives install.lua with scripted answers and verifies the JSON it writes.
-- Run from the resource_manager dir:  lua test/install_test.lua

-- Lua-literal "JSON" (round-trip faithful) ----------------------------------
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
json = { encode = function(v) return serialize(v) end,
         decode = function(s) return load("return " .. s)() end }

-- fs / console stubs --------------------------------------------------------
local FILES, DIRS = {}, { ["/home"] = true, ["/etc"] = true }
fs = {
    exists = function(p) return FILES[p] ~= nil or DIRS[p] == true end,
    read = function(p) return FILES[p] end,
    write = function(p, c) FILES[p] = c; return true end,
    makeDir = function(p) DIRS[p] = true; return true end,
}
console = { print = function(s) print(s) end }

-- Scripted term.readLine ----------------------------------------------------
local answers, idx = {}, 0
term = { readLine = function(_) idx = idx + 1; return answers[idx] or "" end }

local function feed(list) answers = list; idx = 0 end

-- Load installer without auto-running ---------------------------------------
_G.__CARGOCTL_INSTALL_NORUN = true
local Install = dofile("install.lua")

local failures = 0
local function check(cond, label)
    print((cond and "PASS  " or "FAIL  ") .. label)
    if not cond then failures = failures + 1 end
end

-- Scenario A: ship, no advanced -----------------------------------------------
print("== Scenario A: ship install (defaults + dockerPos) ==")
FILES = {}
feed({ "3", "n", "cargo-ship-07", "", "", "", "0,-2,4", "y" })
Install.main()

local shipCfg = json.decode(FILES["/home/ship_controller.json"])
check(shipCfg ~= nil, "ship config written")
check(shipCfg.hostname == "cargo-ship-07", "hostname captured")
check(shipCfg.masterHost == "cargo-master", "masterHost default applied")
check(shipCfg.netSide == "front", "netSide default applied")
check(shipCfg.cargoInventory == "Cargo", "cargoInventory default applied")
check(shipCfg.dockerPos and shipCfg.dockerPos.x == 0 and shipCfg.dockerPos.y == -2
      and shipCfg.dockerPos.z == 4, "dockerPos parsed as vec3")
check(shipCfg.arriveRadius == 75, "advanced default written without prompting")
check(shipCfg.travelTimeout == 180, "advanced travelTimeout default written")
check(FILES["/etc/startup.lua"] and FILES["/etc/startup.lua"]:find("run /home/ship_controller.lua", 1, true) ~= nil,
      "startup entry installed")

-- Scenario B: station, with advanced, choice + bool --------------------------
print("== Scenario B: station install (advanced, choice, bool) ==")
FILES = {}
feed({
    "2",            -- role: station
    "y",            -- configure advanced
    "cargo-dock-ore", -- hostname
    "Ore Dock",     -- displayName
    "DEST",         -- role choice
    "",             -- masterHost default
    "back",         -- netSide
    "1,2,3",        -- dockPos (vec3)
    "",             -- storageInventory default
    "",             -- shipCargoInventory default (advanced)
    "",             -- loadDockPos default (advanced, nil)
    "",             -- unloadDockPos default (advanced, nil)
    "",             -- displaySide default (advanced, nil)
    "5",            -- heartbeatSec (advanced)
    "",             -- pollSec default
    "",             -- transferStable default
    "",             -- autoReleaseSec default
    "y",            -- activeTransfer (advanced bool)
    "n",            -- no startup
})
Install.main()

local dockCfg = json.decode(FILES["/home/station_controller.json"])
check(dockCfg ~= nil, "station config written")
check(dockCfg.hostname == "cargo-dock-ore", "station hostname captured")
check(dockCfg.displayName == "Ore Dock", "displayName captured")
check(dockCfg.role == "DEST", "choice field captured (DEST)")
check(dockCfg.netSide == "back", "netSide override captured")
check(dockCfg.dockPos and dockCfg.dockPos.x == 1 and dockCfg.dockPos.y == 2
      and dockCfg.dockPos.z == 3, "dockPos captured as vec3")
check(dockCfg.heartbeatSec == 5, "advanced int captured")
check(dockCfg.activeTransfer == true, "advanced bool captured (y -> true)")
check(dockCfg.displaySide == nil, "blank optional stays nil")
check(FILES["/etc/startup.lua"] == nil, "no startup entry when declined")

-- Scenario C: choice validation + re-prompt -----------------------------------
print("== Scenario C: invalid choice then valid ==")
FILES = {}
feed({ "2", "n", "d1", "D1", "WRONG", "SOURCE", "", "", "", "", "n" })
Install.main()
local c = json.decode(FILES["/home/station_controller.json"])
check(c.role == "SOURCE", "invalid choice re-prompted then accepted")

print("== done ==")
if failures > 0 then print(failures .. " FAILURE(S)"); os.exit(1)
else print("ALL CHECKS PASSED") end
