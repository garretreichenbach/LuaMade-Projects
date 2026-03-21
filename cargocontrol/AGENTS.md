# cargocontrol
cargocontrol is a GUI-based logistics management system for LuaMade computers with a reusable GUI library.

## GUI Library (gui_lib.lua)

A reusable, object-oriented GUI framework built on the LuaMade Graphics API with automatic resizing support.

**Key Features:**
- Automatic rescaling every draw frame to match window size changes
- Console clearing to prevent unwanted text input interference
- Layered rendering system (Background, Panels, Components, Overlay, Effects)
- Reusable components: Panel, Button, Text, HorizontalLayout, VerticalLayout
- GUIManager for rendering loop and component management

**Components:**
- `GUIManager`: Main controller for GUI rendering and events
- `Component`: Base class for all UI elements  
- `Panel`: Container component with title and border
- `Button`: Interactive button with hover/pressed states
- `Text`: Text display with color customization
- `HorizontalLayout`: Auto-layout for horizontal arrangement
- `VerticalLayout`: Auto-layout for vertical arrangement

**Files:**
- `gui_lib.lua`: Core library implementation
- `gui_demo.lua`: Working demo dashboard wired to real backend managers

## Demo Dashboard (gui_demo.lua)

A fully integrated demo that wires the GUI library to the real backend managers. Run this file directly in LuaMade to see the app in action.

**Layout (4 panels):**
- **Overview** (top strip): live fleet and request count summaries, color-coded by status
- **Fleets** (left half): up to 5 fleet rows refreshed each frame from `FleetManager`, color-coded by status (green=IDLE, yellow=IN_TRANSIT, cyan=ASSIGNED, orange=REPAIRING, blue=DOCKED)
- **Request Queue** (right half): up to 6 active/pending request rows from `RequestManager`, color-coded by status
- **Status Bar** (bottom): feedback message updated by each button action

**Buttons and actions:**
- `Assign Idle` — assigns the first idle fleet to the oldest pending request via `fm:assignFleet()`
- `Request Repair` — creates a REPAIR request and marks the first non-repairing fleet as REPAIRING
- `New Cargo Request` — creates a random CARGO request via `rm:createRequest()`
- `Cancel Pending` — cancels the oldest pending request via `rm:cancel()`

**Demo seeding:** On first run (no saved requests on disk), 3 requests and 4 fleets in varied statuses are seeded. Subsequent runs load saved state from disk.

## Backend Modules

### fleet_manager.lua
Tracks known fleets and ships, polls live status from the game API, and assigns fleets to pending requests.
- `FleetManager.new(entity, requestManager, network)` — `entity=nil` disables live polling (demo/stub mode)
- `fm:assignFleet(requestId)` — finds first IDLE fleet, assigns it, updates RequestManager
- `fm:getFleetList()` / `fm:countByStatus()` — query helpers for the GUI

### request_manager.lua
Manages the full lifecycle of cargo/logistics requests (PENDING → ASSIGNED → IN_TRANSIT → COMPLETE | FAILED).
- Persists requests to disk (`/home/cargocontrol/requests.json`) so state survives restarts
- `rm:createRequest(params)`, `rm:assign()`, `rm:cancel()`, `rm:getPending()`, `rm:getActive()`, `rm:countByStatus()`

### network.lua
Typed message protocol over the LuaMade `net` API. Hub broadcasts fleet commands; ships send heartbeats back. `network=nil` is safe for demo/offline use.

### config.lua
Persists settings, base registry, route definitions, and fleet bindings to the virtual filesystem under `/home/cargocontrol/`.

cargocontrol is a GUI-based logistics management system for LuaMade computers. It allows users to automate and control their logistics via a request-based system. It can assign shipyards to replenish and repair fleets, automate cargo delivery between bases, and more.

# LuaMade
LuaMade is a ComputerCraft-style mod for StarMade that adds scriptable Lua computers to the game.
LuaMade API Documentation is available at https://garretreichenbach.github.io/Logiscript/