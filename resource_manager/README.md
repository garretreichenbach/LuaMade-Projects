# CargoControl — Fleet Cargo Delivery System

An automated logistics system for **LuaMade / Logiscript** (StarMade). Players assign
cargo ships to haul goods between docks on distributed stations. It is built from
three cooperating programs that talk to each other over LuaMade Network Modules.

```
        ┌─────────────────────────┐
        │   MASTER CONTROL         │   resource_manager.lua (+ modules)
        │   "cargo-master"         │   • dashboard / request queue
        │                          │   • discovers ships & docks
        └─────────┬───────────────┘   • dispatches delivery ORDERs
                  │  network (mailbox "cargoctl")
        ┌─────────┴───────────────┬───────────────────────────┐
        │                         │                           │
┌───────▼────────┐      ┌─────────▼────────┐        ┌─────────▼────────┐
│ STATION/DOCK   │      │ STATION/DOCK     │        │ CARGO SHIP        │
│ station_       │      │ station_         │        │ ship_             │
│ controller.lua │      │ controller.lua   │        │ controller.lua    │
│ role=SOURCE    │      │ role=DEST        │        │ flies & docks     │
│ rail LOAD docks│      │ rail UNLOAD docks│        │ rail DOCKER block │
└────────────────┘      └──────────────────┘        └───────────────────┘
```

## The three programs

| Program | Runs on | Job |
|---|---|---|
| **`resource_manager.lua`** | A central computer (the "master") | Interactive dashboard. Discovers ships and docks, lets you queue deliveries between docks, assigns ships, and tracks every request to completion. Optional automation auto-assigns idle ships to pending requests. |
| **`station_controller.lua`** | The computer on each loading/unloading station | Registers the dock and its role (`SOURCE`/`DEST`/`BOTH`). Supervises ships sitting on its rail **LOAD**/**UNLOAD** docks, detects when a transfer is complete, and **undocks** the finished ship (a ship can't release itself from a rail). Reports occupancy and storage levels. |
| **`ship_controller.lua`** | The computer on each cargo ship | Receives a delivery ORDER, flies to the pickup sector, docks to the nearest rail LOAD dock, waits for the load, flies to the dropoff sector, docks to the nearest rail UNLOAD dock, waits for the unload, and reports DONE. |

## Settings live in JSON

Every program reads its settings from a JSON config file — you never edit Lua to
configure a node. The values baked into each script are only a boot-time fallback.

| Role | Config file | Example template |
|---|---|---|
| Master | `/home/resource_manager/config.json` | `config/master.example.json` |
| Station | `/home/station_controller.json` | `config/station.example.json` |
| Ship | `/home/ship_controller.json` | `config/ship.example.json` |

You can author these two ways:
1. **Interactive installer (recommended)** — `run /home/install.lua` and answer the
   prompts. It writes the JSON for you and can add a boot entry.
2. **By hand** — copy the matching `config/*.example.json` to the config path above
   and edit it.

## Installer

`install.lua` configures a computer for one role. Copy it onto the computer and run:

```
run /home/install.lua
```

It will:
1. Ask which role this computer is (master / station / ship).
2. Walk you through that role's settings — press **Enter** to accept each `[default]`.
   Answer `y` at the start to also configure advanced settings.
3. Write the JSON config to the correct path.
4. Optionally add `run <program>` to `/etc/startup.lua` so it launches on boot.

Re-running the installer pre-fills the prompts with your current config, so it
doubles as a settings editor. The installer only writes config (and optional
startup) — the program file itself must already be on the computer.

## Quick start

> The fastest path for each computer: copy the program file(s) + `install.lua`
> onto it, then `run /home/install.lua`. The manual steps below are the equivalent
> done by hand.

### 1. Master control
1. Place a Computer Block and a **Network Module** beside it.
2. Copy the `resource_manager/` folder to the computer at `/home/resource_manager/`.
3. Edit `/home/resource_manager/config.json` if needed (see **Config** below) — the
   default network hostname is `cargo-master`.
4. Run it:
   ```
   run /home/resource_manager/resource_manager.lua
   ```

### 2. Each dock station
1. Build your dock with rail **LOAD** blocks (for pickup/SOURCE docks) or rail
   **UNLOAD** blocks (for delivery/DEST docks), linked to a Storage named `Cargo`.
2. Place a Computer Block + **Network Module** on the station.
3. Copy `station_controller.lua` to `/home/station_controller.lua` and run it once to
   generate `/home/station_controller.json`. Stop it, edit the config:
   - `hostname` — unique, e.g. `cargo-dock-ore`
   - `displayName` — friendly name shown on the dashboard
   - `role` — `SOURCE` (cargo is picked up here) or `DEST` (cargo is delivered here)
   - `masterHost` — must match the master's hostname (`cargo-master`)
   - `dockPos` — *(recommended)* the local block coordinates of the dock's rail
     block, e.g. `{ "x": 0, "y": 0, "z": 8 }`. Ships will fly to this exact point
     before snapping onto the rail, instead of aiming at the station's centre.
     The station resolves it to a world position automatically.
4. Run it:
   ```
   run /home/station_controller.lua
   ```

### 3. Each cargo ship
1. Build the ship with: an **AI Module**, a **Rail Docker** block, a Storage named
   `Cargo`, a Computer Block, and a **Network Module** beside the computer.
2. Copy `ship_controller.lua` to `/home/ship_controller.lua` and run it once to
   generate `/home/ship_controller.json`. Stop it, edit the config:
   - `hostname` — unique, e.g. `cargo-ship-01`
   - `masterHost` — `cargo-master`
   - `dockerPos` — the **local block coordinates** of the ship's Rail Docker block,
     e.g. `{ "x": 0, "y": -2, "z": 4 }`. (Alternatively set `dockerSide` to a side
     adjacent to the computer.)
3. Run it:
   ```
   run /home/ship_controller.lua
   ```

Tip: put `run /home/ship_controller.lua` (or the station/master equivalent) in
`/etc/startup.lua` so it launches automatically on boot.

### 4. Operate
On the master dashboard:
- **Discover Nodes** — broadcast a ping so ships and docks register (also happens
  automatically every `discoverIntervalSec`).
- **New Request** — queue a delivery between a live SOURCE dock and a live DEST dock.
- **Assign Ship** — dispatch the oldest pending request to an idle ship.
- **Automation** — when ON, pending requests are auto-assigned to idle ships.
- **Cancel Pending** — drop the oldest pending request.

## Config reference

### Master — `/home/resource_manager/config.json`
| Key | Default | Meaning |
|---|---|---|
| `hostname` | `cargo-master` | Master's network hostname (nodes target this). |
| `netSide` | `front` | Side the Network Module is on. |
| `automationEnabled` | `false` | Auto-assign idle ships to pending requests. |
| `discoverIntervalSec` | `15` | How often to broadcast discovery. |
| `staleTimeoutSec` | `30` | Drop nodes silent for this long. |
| `requestHistoryLimit` | `50` | Completed/failed requests kept on disk. |
| `demoMode` | `false` | Seed fake ships/docks for UI testing without hardware. |

### Ship — `/home/ship_controller.json`
| Key | Default | Meaning |
|---|---|---|
| `netSide` | `front` | Side of the Network Module. |
| `masterHost` | `cargo-master` | Master hostname. |
| `hostname` | `cargo-ship-01` | This ship's hostname (make unique). |
| `cargoInventory` | `Cargo` | Named storage used for cargo. |
| `dockerPos` | `nil` | Local coords `{x,y,z}` of the Rail Docker block. |
| `dockerSide` | `nil` | Alternative: side adjacent to the computer. |
| `homeSector` | `nil` | Sector `{x,y,z}` to idle in when free. |
| `arriveRadius` / `dockRadius` | `75` / `6` | Approach and docking nudge radii (blocks). |
| `travelTimeout` | `180` | Seconds before a leg is declared failed. |

### Station — `/home/station_controller.json`
| Key | Default | Meaning |
|---|---|---|
| `netSide` | `front` | Side of the Network Module. |
| `masterHost` | `cargo-master` | Master hostname. |
| `hostname` | `cargo-dock-01` | This dock's hostname (make unique). |
| `displayName` | `Dock 01` | Friendly name on the dashboard. |
| `role` | `SOURCE` | `SOURCE`, `DEST`, or `BOTH`. |
| `dockPos` | `nil` | **Local** block coords `{x,y,z}` of this dock's rail block. Ships aim here instead of the station centre — set it for reliable auto-docking. |
| `loadDockPos` / `unloadDockPos` | `nil` | Per-direction overrides of `dockPos` (use on `BOTH` docks that load *and* unload at different rails). |
| `storageInventory` | `Cargo` | Named storage holding station cargo. |
| `autoReleaseSec` | `120` | Safety timeout to undock a stuck ship. |
| `activeTransfer` | `false` | Also move items via the inventory API (fallback if the rail blocks aren't storage-linked). |

## How a delivery runs

1. Ships and docks `ANNOUNCE` themselves; the master records them and replies `WELCOME`.
2. You create a request (`SOURCE` dock → `DEST` dock) and assign it.
3. The master sends an `ORDER` to an idle ship with both docks' sectors and entity IDs.
4. The ship flies to the pickup sector, finds the dock by entity ID, and docks to its
   nearest rail **LOAD** dock; rail load blocks fill the hold.
5. When loaded, the ship asks the station to `RELEASE` it (the station undocks it),
   then flies to the dropoff sector and docks to the nearest rail **UNLOAD** dock.
6. When the hold is empty, the ship is released again and reports `DONE`; the master
   marks the request **COMPLETE** and frees the ship.

The ship streams `PROGRESS` updates at each stage so the dashboard shows live status.

## Testing

Two offline harnesses stub the LuaMade runtime so the logic can be checked without
the game:

```
cd resource_manager
lua test/sim.lua           # master-side flow: discovery → assign → dispatch → progress → done
lua test/install_test.lua  # installer: prompts, defaults, vec3/choice/bool parsing, startup
```

## Files

```
resource_manager/
├── install.lua             # interactive installer (run on any node)
├── resource_manager.lua    # master control entry point
├── protocol.lua            # shared network message contract
├── config.lua              # master config / dock & homebase registries
├── request_manager.lua     # delivery request lifecycle
├── fleet_manager.lua       # live ship/dock registry + dispatcher
├── gui.lua                 # dashboard UI
├── ship_controller.lua     # STANDALONE — runs on each cargo ship
├── station_controller.lua  # STANDALONE — runs on each dock station
├── config/                 # editable example JSON config templates
│   ├── master.example.json
│   ├── ship.example.json
│   └── station.example.json
└── test/
    ├── sim.lua             # master-side simulation / test harness
    └── install_test.lua    # installer test harness
```
