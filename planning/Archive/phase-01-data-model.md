# Phase 01: Data Model

## Goal

Define a cache-oriented data model that makes the bounded 9-square neighborhood the center of the system.

## Core design principle

The model should store concrete nearby sources and derived summaries. It should not store a synthetic merged container as the authoritative truth. The Workshop fork's approach — `ItemContainer("proxInv")` with `getItems():addAll(items)` copying every item — is the explicit anti-pattern.

**Efficiency-first:** Every layer stores the minimum state needed. No redundant copies of data that can be derived. No speculative pre-computation. Lazy everywhere.

**DRY rule:** These data structures are defined HERE and only here. Other phases reference this phase for shapes — they do not redefine them.

## Data layers

### Layer A: Active neighborhood

Purpose:

- Represent the exact current spatial working set.

Concrete Lua shape:

```lua
ProxState = {
    epoch = 0,                       -- integer, bumps on square change
    playerSquareKey = nil,           -- string "x_y_z"
    playerSquare = nil,              -- IsoGridSquare reference
    activeSquares = {},              -- squareKey -> { sq=IsoGridSquare, reachable=bool }
    dirty = false,                   -- full neighborhood needs rebuild
    lastRebuildMs = 0,               -- getTimestampMs() at last rebuild
}
```

Properties:

- Maximum of 9 squares (player + 8 adjacent same-Z). Same-Z = same floor level. Stacked containers on one tile are all in this square's object list.
- Rebuilt only when `playerObj:getCurrentSquare()` differs from stored reference (NOT on `OnPlayerMove`, which fires every frame while moving).
- `canReachTo()` is called once per square per rebuild — it is cheap (integer math + small object-list scans, no pathfinding).

### Layer A2: Scan state machine (budgeted scanning)

Purpose:

- Track the progress of incremental discovery across frames. Ensures dense neighborhoods never cause frame spikes.

Concrete Lua shape:

```lua
ScanState = {
    status = "idle",                 -- "idle" | "scanning" | "ready"
    scanEpoch = 0,                   -- epoch this scan targets
    squareQueue = {},                -- ordered list of squareKeys to discover
    squareQueueIdx = 1,              -- next index in squareQueue to process
    currentSquareKey = nil,          -- square currently being discovered (nil if between squares)
    objectIdx = 0,                   -- resume index within current square's object list
    objectPhase = "worldItems",      -- "worldItems" | "corpses" | "containers" | "done"
    pendingSquareStates = {},        -- squareKey -> SquareState (partial results accumulating)
    budgetMs = 3,                    -- max ms to spend per OnTick (configurable)
    ticksElapsed = 0,               -- ticks since scan started (measures background-load latency)
    lastCompleteResults = nil,       -- pointer to last fully-completed scan data (stale-while-building)
}
```

Properties:

- When a new epoch starts, `status` transitions from `idle` → `scanning`. The scanner queues all active squares.
- Each `Events.OnTick`, the scanner processes objects from the queue within `budgetMs`. It tracks progress at object granularity — a single square with 200 corpses can be split across multiple ticks.
- When all squares are processed, `status` transitions `scanning` → `ready`, and results are promoted to the live state. `lastCompleteResults` is updated.
- While `status == "scanning"`, queries read from `lastCompleteResults` (stale-while-building pattern). The UI stays responsive with data from the previous epoch.
- `budgetMs` is tunable via `ProxConfig`. Default 3ms targets ~18% of a 16.6ms frame at 60fps.
- `ticksElapsed` measures how many frames a scan took to complete. This is a key performance metric.

### Layer B: Square state

Purpose:

- Store discovered sources on each active square.

Concrete Lua shape per square:

```lua
SquareState = {
    squareKey = "x_y_z",
    square = nil,                    -- IsoGridSquare reference
    reachable = true,
    version = 0,                     -- bumps on any change
    containers = {},                 -- list of { obj=IsoObject, container=ItemContainer, containerIdx=int }
    corpses = {},                    -- list of { obj=IsoDeadBody, container=ItemContainer }
    worldItems = {},                 -- list of { obj=IsoWorldInventoryObject, item=InventoryItem }
    lastDiscoveryReason = "init",    -- "init" | "movement" | "objectAdded" | "objectRemoved" | "fallback"
}
```

Properties:

- Source lists are references, not copied item payloads.
- `containers` includes multi-container objects — iterate `obj:getContainerCount()` and add `obj:getContainerByIndex(i)` for each.
- `worldItems` are individual `InventoryItem` references (via `obj:getItem()`), NOT containers. They cannot be iterated like containers.
- `corpses` use `obj:getContainer()` inherited from `IsoObject`, set in constructor to the dead character's inventory.

### Layer C: Source state

Purpose:

- Track each concrete reachable source for query and transfer resolution.

Concrete Lua shape per source:

```lua
SourceState = {
    sourceKey = "x_y_z:container:objIdx:cIdx",  -- globally unique
    sourceType = "container",        -- "container" | "corpse" | "worldItem"
    squareKey = "x_y_z",
    reachable = true,
    ref = nil,                       -- ItemContainer for container/corpse, InventoryItem for worldItem
    objRef = nil,                    -- the IsoObject/IsoDeadBody/IsoWorldInventoryObject
    lastKnownItemCount = 0,
    lastScannedEpoch = 0,
    dirty = false,
}
```

Properties:

- For `sourceType == "worldItem"`, `ref` is an `InventoryItem` and `lastKnownItemCount` is always 1.
- For `sourceType == "container"` or `"corpse"`, `ref` is an `ItemContainer`.
- This is the unit that transfer and query logic operates against.
- Transfer targets a specific `ItemContainer` via `ISInventoryTransferAction`, so the source ref must be the actual container object.

### Layer D: Aggregate state

Purpose:

- Store derived summaries for the current neighborhood epoch.

Concrete Lua shape:

```lua
AggregateState = {
    aggregateEpoch = 0,
    sourceKeys = {},                 -- ordered list
    countsByType = {},               -- itemType -> totalQuantity
    totalItemCount = 0,
    totalSourceCount = 0,
    buildReason = "init",
    builtAtMs = 0,                   -- getTimestampMs()
    buildDurationMs = 0,
    valid = false,
}
```

Properties:

- Built lazily on first query after invalidation.
- Invalidated when any relevant square or source becomes dirty.
- `countsByType` is the fast-path for "does nearby have item X?" — O(1) average lookup.

## Identity strategy

- Square key: `tostring(sq:getX()) .. "_" .. tostring(sq:getY()) .. "_" .. tostring(sq:getZ())`
- Source key: `squareKey .. ":" .. sourceType .. ":" .. objectIndex .. ":" .. containerIndex`
- Epoch: monotonically increasing integer, never resets during a session.
- Never key aggregate state directly to UI widgets.

## Required invariants

- Every included source belongs to exactly one active square.
- Every aggregate count belongs to exactly one aggregate epoch.
- Rebuilding the prox-view cannot mutate source truth.
- Reachability is stored as data, not recomputed casually in every query path.
- World items (`IsoWorldInventoryObject`) are tracked as single-item sources, not as containers.
- Multi-container objects contribute one source entry per container index.
- At most one scan is in progress at any time. A new epoch cancels an in-progress scan and restarts.
- While scanning, all queries read from `lastCompleteResults`. No partial scan data is exposed to consumers.

## Implementation notes

- Keep the model small enough to log and inspect.
- Prefer explicit invalidation flags over implicit "maybe stale" behavior.
- Design the model so a future ZombieBuddy helper could populate or validate it without changing the public shape.
- Assume pathological local density (100,000+ items, 100+ sources) and store references, not copied payloads.
- Prefer Lua tables with string keys for O(1) average membership and count lookups.
- The scan state machine is the mechanism that guarantees smooth gameplay under density. It is not optional — it is the primary performance architecture.
- No module other than `ProxState.lua` should define table constructors for these structures. Other modules import and use them.

## Deliverables

| # | Deliverable | File |
|---|-------------|------|
| 1 | ProxState module with layer A/A2/B/C/D table constructors | `media/lua/shared/ProxInventory/ProxState.lua` |
| 2 | Key generation functions (squareKey, sourceKey) | `media/lua/shared/ProxInventory/ProxKeys.lua` |
| 3 | State reset/init function | Part of ProxState module |
| 4 | Epoch management (bump, compare) | Part of ProxState module |
| 5 | ScanState management (start, advance, complete) | Part of ProxState module |

## Tests for this phase

| # | Test | Method | Pass criteria |
|---|------|--------|---------------|
| 1 | Square key generation is deterministic | Off-game Lua: call squareKey with same x,y,z twice | Same string both times |
| 2 | Square key is unique per coordinate | Off-game Lua: generate keys for (0,0,0), (1,0,0), (0,1,0) | All different |
| 3 | Source key embeds square key | Off-game Lua: parse sourceKey | Starts with parent squareKey |
| 4 | Epoch bumps are monotonic | Off-game Lua: bump epoch 100 times | Each value > previous |
| 5 | State init produces empty valid structure | Off-game Lua: create ProxState | All layers exist, all counts zero, dirty=false |
| 6 | AggregateState invalidates on dirty | Off-game Lua: set dirty, check valid | valid == false after dirty |
| 7 | World item source has itemCount=1 always | Off-game Lua: create worldItem source | lastKnownItemCount == 1 |
| 8 | ScanState starts as idle | Off-game Lua: create ScanState | status == "idle", squareQueue empty |
| 9 | ScanState transitions idle → scanning | Off-game Lua: start scan with 9 squares | status == "scanning", squareQueue has 9 entries |
| 10 | ScanState tracks object-level progress | Off-game Lua: advance scan by 5 objects | objectIdx == 5, squareQueueIdx unchanged |
| 11 | ScanState transitions scanning → ready | Off-game Lua: complete all queued squares | status == "ready", ticksElapsed > 0 |
| 12 | lastCompleteResults preserved during scan | Off-game Lua: start new scan | lastCompleteResults still points to previous data |

## Grounding references

- `PZCodebase/Lua/shared/Items/ItemUtils.lua` — `ItemUtils.getContainers(character)` confirms container lists are built as object references, not copied payloads.
- `PZCodebase/Lua/client/ISUI/ISInventoryPage.lua` — `ISInventoryPage.dirtyUI` calls `refreshBackpacks()`, confirming our data model must be independent of UI refresh cycles.
- `PZCodebase/Java/source/zombie/iso/IsoGridSquare.java` — `getObjects()` returns `PZArrayList<IsoObject>` (everything including walls), `getWorldObjects()` returns `ArrayList<IsoWorldInventoryObject>` (floor items only), `getStaticMovingObjects()` returns `ArrayList<IsoMovingObject>` (corpses/NPCs).
- `PZCodebase/Java/source/zombie/iso/objects/IsoWorldInventoryObject.java` — extends `IsoObject`, has `getItem()` returning `InventoryItem`. This is a single dropped item, NOT a container.
- Multi-container support: `IsoObject.getContainerCount()` and `getContainerByIndex(i)` — double-door fridges and similar have `getContainerCount() > 1`.

## Exit criteria

- Cache layers are defined with concrete Lua table shapes.
- Identity and invalidation rules are explicit.
- The distinction between container sources, corpse sources, and world-item sources is enforced at the data model level.
- A reviewer can explain where each kind of state belongs and where it does not belong.
