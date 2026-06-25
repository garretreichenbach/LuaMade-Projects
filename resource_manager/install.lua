-- /home/install.lua
-- CargoControl :: Interactive Installer
-- ----------------------------------------------------------------------------
-- Run this on a computer to configure it for one of the three CargoControl
-- roles. It asks which role you are installing, walks you through that role's
-- settings (press Enter to accept the shown default), writes the settings to a
-- JSON config file, and can install a startup entry so the program launches on
-- boot.
--
--   run /home/install.lua
--
-- The installer only writes the JSON config (and optionally /etc/startup.lua);
-- make sure the matching program file is already on this computer:
--   master  -> /home/resource_manager/resource_manager.lua (+ its modules)
--   station -> /home/station_controller.lua
--   ship    -> /home/ship_controller.lua
-- ----------------------------------------------------------------------------

-- ============================================================================
-- Role definitions: config path, program path, and the settings schema.
-- Each field: { key, label, default, kind, advanced }
--   kind = "string" | "int" | "number" | "bool" | "choice" | "vec3"
--   choice fields add `options = { ... }`; vec3 fields are optional ({x,y,z} or nil)
-- ============================================================================

local ROLES = {
    master = {
        title = "Master Control",
        configPath = "/home/resource_manager/config.json",
        programPath = "/home/resource_manager/resource_manager.lua",
        fields = {
            { key = "hostname",            label = "Network hostname",          default = "cargo-master", kind = "string" },
            { key = "netSide",             label = "Network Module side",       default = "front",        kind = "string" },
            { key = "automationEnabled",   label = "Auto-assign idle ships",    default = false,          kind = "bool" },
            { key = "discoverIntervalSec", label = "Discovery interval (s)",    default = 15,             kind = "int",  advanced = true },
            { key = "staleTimeoutSec",     label = "Stale node timeout (s)",    default = 30,             kind = "int",  advanced = true },
            { key = "requestHistoryLimit", label = "Request history limit",     default = 50,             kind = "int",  advanced = true },
            { key = "demoMode",            label = "Demo mode (fake nodes)",    default = false,          kind = "bool", advanced = true },
        },
    },
    station = {
        title = "Station / Dock Controller",
        configPath = "/home/station_controller.json",
        programPath = "/home/station_controller.lua",
        fields = {
            { key = "hostname",           label = "Network hostname",        default = "cargo-dock-01", kind = "string" },
            { key = "displayName",        label = "Display name",            default = "Dock 01",       kind = "string" },
            { key = "role",               label = "Dock role",               default = "SOURCE",        kind = "choice", options = { "SOURCE", "DEST", "BOTH" } },
            { key = "masterHost",         label = "Master hostname",         default = "cargo-master",  kind = "string" },
            { key = "netSide",            label = "Network Module side",     default = "front",         kind = "string" },
            { key = "dockPos",            label = "Dock rail block coords",  default = nil,             kind = "vec3" },
            { key = "storageInventory",   label = "Station storage name",    default = "Cargo",         kind = "string" },
            { key = "shipCargoInventory", label = "Ship cargo storage name", default = "Cargo",         kind = "string", advanced = true },
            { key = "loadDockPos",        label = "LOAD dock coords (BOTH)",  default = nil,            kind = "vec3",   advanced = true },
            { key = "unloadDockPos",      label = "UNLOAD dock coords (BOTH)", default = nil,           kind = "vec3",   advanced = true },
            { key = "displaySide",        label = "Status display side",     default = nil,             kind = "string", advanced = true },
            { key = "heartbeatSec",       label = "Heartbeat interval (s)",  default = 3,               kind = "int",    advanced = true },
            { key = "pollSec",            label = "Monitor tick (s)",        default = 1,               kind = "int",    advanced = true },
            { key = "transferStable",     label = "Transfer-stable polls",   default = 4,               kind = "int",    advanced = true },
            { key = "autoReleaseSec",     label = "Auto-release timeout (s)", default = 120,             kind = "int",    advanced = true },
            { key = "activeTransfer",     label = "Active inventory transfer", default = false,         kind = "bool",   advanced = true },
        },
    },
    ship = {
        title = "Cargo Ship Controller",
        configPath = "/home/ship_controller.json",
        programPath = "/home/ship_controller.lua",
        fields = {
            { key = "hostname",       label = "Network hostname",        default = "cargo-ship-01", kind = "string" },
            { key = "masterHost",     label = "Master hostname",         default = "cargo-master",  kind = "string" },
            { key = "netSide",        label = "Network Module side",     default = "front",         kind = "string" },
            { key = "cargoInventory", label = "Cargo storage name",      default = "Cargo",         kind = "string" },
            { key = "dockerPos",      label = "Rail Docker local coords", default = nil,            kind = "vec3" },
            { key = "dockerSide",     label = "Rail Docker side (if no coords)", default = nil,     kind = "string", advanced = true },
            { key = "displaySide",    label = "Status display side",     default = nil,             kind = "string", advanced = true },
            { key = "homeSector",     label = "Home/idle sector",        default = nil,             kind = "vec3",   advanced = true },
            { key = "arriveRadius",   label = "Approach radius (blocks)", default = 75,             kind = "int",    advanced = true },
            { key = "dockRadius",     label = "Docking nudge radius",    default = 6,               kind = "int",    advanced = true },
            { key = "dockAttempts",   label = "Docking attempts",        default = 30,              kind = "int",    advanced = true },
            { key = "transferStable", label = "Transfer-stable polls",   default = 4,               kind = "int",    advanced = true },
            { key = "travelTimeout",  label = "Travel timeout (s)",      default = 180,             kind = "int",    advanced = true },
        },
    },
}

-- ============================================================================
-- IO helpers (use globals so the installer is testable with stubs)
-- ============================================================================

local function out(s) console.print(s) end

local function readLine(promptText)
    if term and term.readLine then
        local v = term.readLine(promptText)
        return v ~= nil and tostring(v) or ""
    end
    -- Fallback for environments without term.readLine.
    out(promptText)
    return ""
end

local function trim(s)
    return (tostring(s or ""):gsub("^%s*(.-)%s*$", "%1"))
end

local function fmtDefault(field)
    local d = field.default
    if field.kind == "vec3" then
        if d then return string.format("%d,%d,%d", d.x, d.y, d.z) else return "none" end
    elseif field.kind == "bool" then
        return d and "y" or "n"
    elseif d == nil then
        return "none"
    end
    return tostring(d)
end

-- ============================================================================
-- Field prompting
-- ============================================================================

local function parseVec3(s)
    -- Accepts "x,y,z" or "x y z".
    local x, y, z = s:match("^%s*(-?%d+)%s*[, ]%s*(-?%d+)%s*[, ]%s*(-?%d+)%s*$")
    if x then return { x = tonumber(x), y = tonumber(y), z = tonumber(z) } end
    return nil
end

local function promptField(field)
    local hint = fmtDefault(field)
    while true do
        local suffix = ""
        if field.kind == "choice" then
            suffix = " (" .. table.concat(field.options, "/") .. ")"
        elseif field.kind == "bool" then
            suffix = " (y/n)"
        elseif field.kind == "vec3" then
            suffix = " (x,y,z or blank)"
        end
        local raw = trim(readLine(string.format("  %s%s [%s]: ", field.label, suffix, hint)))

        if raw == "" then
            return field.default -- accept default (may be nil)
        end

        if field.kind == "string" then
            return raw
        elseif field.kind == "int" or field.kind == "number" then
            local n = tonumber(raw)
            if n then return field.kind == "int" and math.floor(n) or n end
            out("    ! Please enter a number.")
        elseif field.kind == "bool" then
            local l = raw:lower()
            if l == "y" or l == "yes" or l == "true" then return true end
            if l == "n" or l == "no" or l == "false" then return false end
            out("    ! Please answer y or n.")
        elseif field.kind == "choice" then
            local up = raw:upper()
            for _, opt in ipairs(field.options) do
                if up == opt then return opt end
            end
            out("    ! Choose one of: " .. table.concat(field.options, ", "))
        elseif field.kind == "vec3" then
            local v = parseVec3(raw)
            if v then return v end
            out("    ! Enter coordinates as x,y,z (e.g. 0,-2,4).")
        end
    end
end

-- ============================================================================
-- JSON write
-- ============================================================================

local function writeConfig(path, cfg)
    -- Ensure the parent directory exists.
    local dir = path:match("^(.*)/[^/]+$")
    if dir and dir ~= "" and not fs.exists(dir) then
        fs.makeDir(dir)
    end
    local ok, encoded = pcall(json.encode, cfg)
    if not ok then return false, "could not encode JSON" end
    fs.write(path, encoded)
    return true
end

local function installStartup(programPath)
    local line = "run " .. programPath .. "\n"
    local existing = fs.exists("/etc/startup.lua") and fs.read("/etc/startup.lua") or ""
    if existing:find(programPath, 1, true) then
        return true -- already present
    end
    fs.write("/etc/startup.lua", existing .. line)
    return true
end

-- ============================================================================
-- Main flow
-- ============================================================================

local function chooseRole()
    out("")
    out("  Which role is this computer?")
    out("    1) Master Control   (the dashboard / coordinator)")
    out("    2) Station / Dock   (loads or unloads cargo)")
    out("    3) Cargo Ship       (hauls cargo between docks)")
    while true do
        local raw = trim(readLine("  Select [1-3]: ")):lower()
        if raw == "1" or raw == "master" then return "master" end
        if raw == "2" or raw == "station" or raw == "dock" then return "station" end
        if raw == "3" or raw == "ship" then return "ship" end
        out("    ! Enter 1, 2, or 3.")
    end
end

local function main()
    out("============================================")
    out("  CargoControl Installer")
    out("============================================")

    local roleKey = chooseRole()
    local role = ROLES[roleKey]

    out("")
    out("  Installing: " .. role.title)
    out("  Config file: " .. role.configPath)
    out("  (press Enter to accept the [default] for each setting)")
    out("")

    -- Load any existing config so re-running pre-fills current values.
    if fs.exists(role.configPath) then
        local raw = fs.read(role.configPath)
        local ok, prev = pcall(json.decode, raw or "")
        if ok and type(prev) == "table" then
            for _, field in ipairs(role.fields) do
                if prev[field.key] ~= nil then field.default = prev[field.key] end
            end
            out("  (existing config found - current values shown as defaults)")
            out("")
        end
    end

    -- Ask whether to configure advanced settings.
    local doAdvanced = (function()
        local raw = trim(readLine("  Configure advanced settings too? (y/N): ")):lower()
        return raw == "y" or raw == "yes"
    end)()

    out("")
    local cfg = {}
    for _, field in ipairs(role.fields) do
        if field.advanced and not doAdvanced then
            cfg[field.key] = field.default
        else
            cfg[field.key] = promptField(field)
        end
    end

    -- Write config.
    local ok, err = writeConfig(role.configPath, cfg)
    if not ok then
        out("")
        out("  ERROR: " .. tostring(err))
        return
    end
    out("")
    out("  Wrote " .. role.configPath)

    -- Warn if the program file is missing.
    if not fs.exists(role.programPath) then
        out("  NOTE: program file not found at " .. role.programPath)
        out("        copy it onto this computer before running.")
    end

    -- Offer startup install.
    local raw = trim(readLine("  Launch automatically on boot? (y/N): ")):lower()
    if raw == "y" or raw == "yes" then
        installStartup(role.programPath)
        out("  Added boot entry to /etc/startup.lua")
    end

    out("")
    out("  Done. Start it now with:")
    out("    run " .. role.programPath)
    out("============================================")
end

-- Allow tests to require this file without auto-running.
if not _G.__CARGOCTL_INSTALL_NORUN then
    main()
end

return { ROLES = ROLES, promptField = promptField, writeConfig = writeConfig, main = main }
