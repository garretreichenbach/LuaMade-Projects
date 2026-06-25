-- /lib/config.lua
-- ResourceManager Configuration Manager
-- Persists settings, homebase, and extraction station registries to the virtual filesystem.
-- All data is stored as JSON under /home/resource_manager/.

local Config = {}

local CONFIG_DIR  = "/home/resource_manager"
local CONFIG_FILE = CONFIG_DIR .. "/config.json"
local STATIONS_FILE = CONFIG_DIR .. "/stations.json"
local HOMEBASE_FILE = CONFIG_DIR .. "/homebase.json"

-- ============================================================================
-- Defaults
-- ============================================================================

local DEFAULTS = {
    hostname = "cargo-master",   -- network hostname of this master computer
    netSide = "front",           -- side the Network Module is on
    pollIntervalSec = 10,
    requestHistoryLimit = 50,
    automationEnabled = false,   -- auto-assign idle ships to pending requests
    discoverIntervalSec = 15,    -- how often to broadcast a discovery ping
    staleTimeoutSec = 30,        -- drop nodes not heard from in this long
    demoMode = false,            -- seed fake nodes for UI testing without hardware
}

-- ============================================================================
-- Internal helpers
-- ============================================================================

local function ensureDir()
    if not fs.exists(CONFIG_DIR) then
        fs.makeDir(CONFIG_DIR)
    end
end

local function readJSON(path)
    if not fs.exists(path) then
        return nil
    end
    local raw = fs.read(path)
    if not raw or raw == "" then
        return nil
    end
    local ok, data = pcall(json.decode, raw)
    if ok then
        return data
    end
    return nil
end

local function writeJSON(path, data)
    ensureDir()
    local ok, encoded = pcall(json.encode, data)
    if ok then
        fs.write(path, encoded)
        return true
    end
    return false
end

-- ============================================================================
-- Config: general settings
-- ============================================================================

function Config.load()
    local saved = readJSON(CONFIG_FILE)
    if saved then
        for k, v in pairs(DEFAULTS) do
            if saved[k] == nil then
                saved[k] = v
            end
        end
        return saved
    end
    return Config.defaults()
end

function Config.defaults()
    local copy = {}
    for k, v in pairs(DEFAULTS) do
        copy[k] = v
    end
    return copy
end

function Config.save(cfg)
    return writeJSON(CONFIG_FILE, cfg)
end

-- ============================================================================
-- Homebase: the delivery destination
-- { name, sector, inventoryName }
-- ============================================================================

function Config.loadHomebase()
    return readJSON(HOMEBASE_FILE)
end

function Config.saveHomebase(homebase)
    return writeJSON(HOMEBASE_FILE, homebase)
end

function Config.setHomebase(name, sector, inventoryName)
    local homebase = {
        name = name,
        sector = sector,
        inventoryName = inventoryName or "Cargo",
    }
    Config.saveHomebase(homebase)
    return homebase
end

-- ============================================================================
-- Extraction Stations: sources where cargo is picked up
-- { [name] = { name, sector, inventoryName, cargoTypes } }
-- ============================================================================

function Config.loadStations()
    return readJSON(STATIONS_FILE) or {}
end

function Config.saveStations(stations)
    return writeJSON(STATIONS_FILE, stations)
end

function Config.addStation(stations, name, sector, inventoryName, cargoTypes, role)
    stations[name] = {
        name = name,
        sector = sector,
        inventoryName = inventoryName or "Cargo",
        cargoTypes = cargoTypes or {},
        role = role or "SOURCE",
    }
    return Config.saveStations(stations)
end

function Config.removeStation(stations, name)
    stations[name] = nil
    return Config.saveStations(stations)
end

return Config
