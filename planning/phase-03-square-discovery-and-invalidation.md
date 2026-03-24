# Phase 03: Square Discovery and Invalidation

## Goal

Enumerate nearby source objects once per relevant change and invalidate only the affected local state.

## Core design principle

Discover sources by square. Invalidate by square. Do not rebuild the whole proximity model because one local object changed unless the player neighborhood itself changed.

**Efficiency-first:** Discovery is the most expensive operation in the mod. A single square can have 200+ corpses with 10K+ items. This phase MUST implement time-budgeted scanning via `Events.OnTick` so that dense neighborhoods never cause frame spikes. The scanner processes a configurable slice of work per tick and resumes next tick.

**DRY rule:** The discovery routine enumerates and classifies objects. It does NOT build aggregates, inject UI buttons, or compute counts. Those are separate modules (Phase 05, Phase 06). Discovery writes into `SquareState` / `SourceState` structures defined in Phase 01 and stops there.

## Nearby source classes in scope

- **Furniture containers** — objects with `getContainerCount() > 0`. Iterate `getContainerByIndex(0..n)` for multi-container objects (double-door fridges, etc).
- **Corpse inventories** — `IsoDeadBody` objects found via `getStaticMovingObjects()`. Each has `getContainer()`.
- **Loose floor items** — `IsoWorldInventoryObject` found via `getWorldObjects()`. Each wraps a single `InventoryItem` via `getItem()`. These are NOT containers.

## Detailed tasks

1. Define the discovery routine for one square using the correct enumeration APIs.
2. Define how discovery classifies objects into source classes.
3. Define how square discovery writes into `SquareState` and creates `SourceState` entries (structures from Phase 01).
4. Implement the `ProxScanner` OnTick handler with time-budgeted chunked processing.
5. Implement per-square chunked discovery that is resumable at object granularity.
6. Implement scan state machine transitions (idle → scanning → ready).
7. Implement new-epoch-cancels-active-scan logic.
8. Define targeted invalidation for `OnObjectAdded` and `OnObjectAboutToBeRemoved` on active squares.
9. Define fallback invalidation when finer-grained signals are missing.
10. Define full-neighborhood invalidation on player square change (epoch bump from Phase 02).

## Discovery routine per square

The vanilla `refreshBackpacks()` in `ISInventoryPage.lua` (lines 1693-1756) already demonstrates the correct enumeration pattern:

```lua
-- Step 1: Floor items
local worldItems = square:getWorldObjects()  -- ArrayList<IsoWorldInventoryObject>
for i = 0, worldItems:size() - 1 do
    local wo = worldItems:get(i)
    local item = wo:getItem()
    -- classify: worldItem source
end

-- Step 2: Corpses
local movingObjects = square:getStaticMovingObjects()  -- ArrayList<IsoMovingObject>
for i = 0, movingObjects:size() - 1 do
    local mo = movingObjects:get(i)
    if mo:getContainer() ~= nil then
        -- classify: corpse source (IsoDeadBody with inventory)
    end
end

-- Step 3: Furniture containers (NOT getObjects() which includes walls/floors)
local objects = square:getObjects()  -- PZArrayList<IsoObject>
for i = 0, objects:size() - 1 do
    local obj = objects:get(i)
    local containerCount = obj:getContainerCount()
    if containerCount > 0 then
        for c = 0, containerCount - 1 do
            local container = obj:getContainerByIndex(c)
            -- classify: furniture container source
        end
    end
end
```

**Important:** `getObjects()` returns everything on the square (walls, floors, furniture). Only objects with `getContainerCount() > 0` are relevant. `getWorldObjects()` and `getStaticMovingObjects()` return narrower, typed lists.

## Budgeted scanning architecture

### The problem

A single square with 200 corpses × 50 items each = 10,000 items. Processing all 9 squares in one frame could mean 50K+ objects touched in a single tick. At 60fps each frame is ~16.6ms — burning it all on discovery causes visible lag.

### The solution: OnTick-driven chunked scanning

`Events.OnTick` fires once per frame (unpaused). The scanner registers an OnTick handler that processes a slice of the scan queue each frame within a configurable ms budget. When the budget is exhausted, it stops and resumes next frame.

**State machine** (defined in Phase 01 `ScanState`):
```
idle ──(epoch bump)──→ scanning ──(all squares done)──→ ready ──(next epoch)──→ idle
                           ↑                                                      |
                           └──────────────(re-queue on new epoch)────────────────┘
```

### Per-tick processing loop

```lua
function ProxScanner.onTick(tickNumber)
    local scan = ProxState.scan
    if scan.status ~= "scanning" then return end

    local startMs = getTimestampMs()

    while scan.squareQueueIdx <= #scan.squareQueue do
        local squareKey = scan.squareQueue[scan.squareQueueIdx]
        local sqData = ProxState.activeSquares[squareKey]
        if sqData == nil then
            -- square was removed (edge case: epoch changed mid-scan)
            scan.squareQueueIdx = scan.squareQueueIdx + 1
        else
            local done = ProxScanner.discoverSquareChunked(sqData.sq, squareKey, scan)
            if done then
                scan.squareQueueIdx = scan.squareQueueIdx + 1
                scan.objectIdx = 0
                scan.objectPhase = "worldItems"
            end
        end

        -- Check time budget
        if (getTimestampMs() - startMs) >= scan.budgetMs then
            break  -- resume next tick
        end
    end

    scan.ticksElapsed = scan.ticksElapsed + 1

    -- Check if scan is complete
    if scan.squareQueueIdx > #scan.squareQueue then
        ProxScanner.completeScan(scan)
    end
end
```

### Chunked per-square discovery

The inner discovery function is resumable at object granularity:

```lua
function ProxScanner.discoverSquareChunked(square, squareKey, scan)
    local sqState = scan.pendingSquareStates[squareKey]
    if sqState == nil then
        sqState = ProxState.newSquareState(squareKey, square)
        scan.pendingSquareStates[squareKey] = sqState
    end

    -- Phase 1: world items
    if scan.objectPhase == "worldItems" then
        local worldItems = square:getWorldObjects()
        local count = worldItems:size()
        while scan.objectIdx < count do
            local wo = worldItems:get(scan.objectIdx)
            -- classify world item source
            scan.objectIdx = scan.objectIdx + 1
            if (getTimestampMs() - scan.tickStartMs) >= scan.budgetMs then
                return false  -- budget exhausted, resume next tick
            end
        end
        scan.objectPhase = "corpses"
        scan.objectIdx = 0
    end

    -- Phase 2: corpses
    if scan.objectPhase == "corpses" then
        local movingObjects = square:getStaticMovingObjects()
        local count = movingObjects:size()
        while scan.objectIdx < count do
            local mo = movingObjects:get(scan.objectIdx)
            if mo:getContainer() ~= nil then
                -- classify corpse source
            end
            scan.objectIdx = scan.objectIdx + 1
            if (getTimestampMs() - scan.tickStartMs) >= scan.budgetMs then
                return false
            end
        end
        scan.objectPhase = "containers"
        scan.objectIdx = 0
    end

    -- Phase 3: furniture containers
    if scan.objectPhase == "containers" then
        local objects = square:getObjects()
        local count = objects:size()
        while scan.objectIdx < count do
            local obj = objects:get(scan.objectIdx)
            local containerCount = obj:getContainerCount()
            if containerCount > 0 then
                for c = 0, containerCount - 1 do
                    -- classify furniture container source
                end
            end
            scan.objectIdx = scan.objectIdx + 1
            if (getTimestampMs() - scan.tickStartMs) >= scan.budgetMs then
                return false
            end
        end
        scan.objectPhase = "done"
    end

    return true  -- square fully discovered
end
```

### Scan completion

When all squares are discovered:
1. Promote `pendingSquareStates` to live state.
2. Set `scan.status = "ready"`.
3. Set `scan.lastCompleteResults` to point to the new data.
4. Invalidate aggregate counts (Phase 05 rebuilds them lazily on next query).
5. Log: `[ProxInventory] Scan complete: epoch=N, ticks=M, squares=K, sources=S`

### Stale-while-building behavior

While `scan.status == "scanning"`:
- All query functions (Phase 04, Phase 05) read from `scan.lastCompleteResults`.
- The UI shows the previous epoch's containers. This is correct — the player just moved, and showing the old nearby containers for 2-4 frames while the new ones load is invisible to the user.
- If `lastCompleteResults` is nil (first load after mod init), return empty results.

### New epoch during active scan

If the player moves again while a scan is still in progress (walking through a dense area):
1. Cancel the current scan immediately (discard `pendingSquareStates`).
2. Reset `squareQueueIdx`, `objectIdx`, `objectPhase`.
3. Re-queue with the new active squares.
4. `scanEpoch` = new epoch.
5. The partially-built data is discarded. `lastCompleteResults` from the previous completed scan remains valid.

This is correct: if the player is actively walking, showing slightly stale data is fine. The scan will complete once the player stops (or slows down enough for the scanner to catch up).

## Invalidation policy

### Full invalidation (epoch bump)

Use when:

- Player square changes (detected by reference comparison, not OnPlayerMove).
- A forced full refresh is triggered.

### Targeted invalidation via events

`OnObjectAdded(obj)` and `OnObjectAboutToBeRemoved(obj)` each pass a single `IsoObject` parameter — NOT a square. To use these for targeted invalidation:

```lua
local square = obj:getSquare()
if square == nil then return end
local squareKey = makeSquareKey(square)
if activeSquares[squareKey] then
    -- mark that square as dirty, schedule re-discovery
end
```

**Limitation:** These events fire for ANY object on ANY square in the world, not just active squares. The listener must filter by checking if the object's square is in the active neighborhood. This is O(1) with the squareKey lookup.

### Fallback invalidation

Use when:

- The mod detects a UI or inventory change but cannot map it cleanly to one source.
- A container's item count changed without an object add/remove event (e.g., transfer between existing containers).

Fallback should dirty the current active neighborhood epoch, not unrelated world state. This is the tolerated escape hatch — if it fires too often, it means the targeted invalidation is missing important signals.

## Container content change detection gap

**Key limitation:** PZ does not fire `OnObjectAdded`/`OnObjectAboutToBeRemoved` when items move between existing containers (e.g., player transfers an item into a nearby crate). The objects on the square did not change — only their contents did. This means:

- Aggregate counts may become stale after player transfers items.
- Options: (a) dirty on any `ISInventoryTransferAction` completion, (b) periodically check source item counts, (c) accept staleness until next rebuild.
- Recommended: hook transfer completion as a targeted dirty signal. This is a narrow, low-conflict hook.

## Required counters

Counters are defined in Phase 08 (`ProxCounters`). Discovery contributes:

- full neighborhood rebuild count
- targeted square dirty count (from events)
- fallback dirty count
- discovery count per square
- event filter miss count (events on non-active squares, discarded)
- scan ticks elapsed per completion (measures background-load latency)
- scan cancels (new epoch during active scan)
- budget overruns (any tick that exceeded budgetMs — should be zero)

## Deliverables

| # | Deliverable | File |
|---|-------------|------|
| 1 | `discoverSquareChunked(square, squareKey, scan)` — resumable per-square discovery | `media/lua/shared/ProxInventory/ProxDiscovery.lua` |
| 2 | `ProxScanner` module: OnTick handler, scan state machine, queue management | `media/lua/shared/ProxInventory/ProxScanner.lua` |
| 3 | `OnObjectAdded` / `OnObjectAboutToBeRemoved` listener with active-square filter | `media/lua/client/ProxInventory/ProxEvents.lua` |
| 4 | Dirty-flag management functions | Part of ProxState module (Phase 01) |
| 5 | Transfer completion hook (narrow, opt-in) | Part of ProxEvents |

## Tests for this phase

| # | Test | Method | Pass criteria |
|---|------|--------|---------------|
| 1 | Empty square discovers zero sources | Off-game: mock square with no objects | All source lists empty |
| 2 | Furniture container discovered | Off-game: mock square with obj (containerCount=1) | containers list has 1 entry with correct container ref |
| 3 | Multi-container object yields multiple sources | Off-game: mock obj with containerCount=2 | containers list has 2 entries, different containerIdx |
| 4 | Corpse discovered via getStaticMovingObjects | Off-game: mock IsoDeadBody with getContainer() | corpses list has 1 entry |
| 5 | Floor item discovered via getWorldObjects | Off-game: mock IsoWorldInventoryObject with getItem() | worldItems list has 1 entry, item ref correct |
| 6 | Object add on active square dirties that square | Off-game: simulate OnObjectAdded for active square | squareState.dirty = true, other squares unchanged |
| 7 | Object add on non-active square is ignored | Off-game: simulate OnObjectAdded for untracked square | No state change |
| 8 | Object remove on active square dirties that square | Off-game: simulate OnObjectAboutToBeRemoved | squareState.dirty = true |
| 9 | Full rebuild resets all square dirty flags | Off-game: dirty 3 squares, trigger full rebuild | All dirty = false after |
| 10 | Dense corpse pile (100 corpses on 1 square) | Off-game: mock 100 IsoDeadBody objects | 100 corpse sources discovered, no error, reasonable time |
| 11 | Budgeted scan pauses at budget limit | Off-game: mock 200-corpse square, budgetMs=1 | scan.status still "scanning" after first tick, squareQueueIdx or objectIdx partially advanced |
| 12 | Budgeted scan completes across multiple ticks | Off-game: mock dense square, call onTick repeatedly | Eventually scan.status == "ready", all sources discovered |
| 13 | Scan cancel on new epoch | Off-game: start scan, bump epoch mid-scan | Old pendingSquareStates discarded, new scan queued |
| 14 | lastCompleteResults survives during scan | Off-game: complete scan, start new scan | lastCompleteResults still holds previous data |
| 15 | ticksElapsed counts correctly | Off-game: complete scan over 4 ticks | ticksElapsed == 4 |

## Grounding references

- `PZCodebase/Java/source/zombie/Lua/LuaEventManager.java` — registers `OnObjectAdded`, `OnObjectAboutToBeRemoved`, `OnPlayerMove`.
- `PZCodebase/Java/source/zombie/network/packets/AddItemToMapPacket.java` — `triggerEvent("OnObjectAdded", this.obj)` — parameter is `IsoObject`, not square.
- `PZCodebase/Java/source/zombie/iso/IsoGridSquare.java` — `triggerEvent("OnObjectAboutToBeRemoved", obj)` — parameter is `IsoObject`. Also provides `getObjects()`, `getWorldObjects()`, `getStaticMovingObjects()`.
- `PZCodebase/Lua/client/ISUI/ISInventoryPage.lua` lines 1693-1756 — vanilla `refreshBackpacks()` demonstrates the correct 3-step enumeration: worldObjects → staticMovingObjects → objects with containers.
- `PZCodebase/Java/source/zombie/gameStates/IngameState.java` lines 1587-1589 — `Events.OnTick` fires once per frame (unpaused). The correct hook for budgeted scanning.
- `PZCodebase/Lua/client/Foraging/ISSearchManager.lua` lines 46-52, 1191-1201 — vanilla tick-modulo scheduling. Proves the engine supports spreading work across frames.

## Performance posture

- **Discovery is time-budgeted per frame.** No single tick may exceed `budgetMs` (default 3ms, ~18% of a 16.6ms frame at 60fps).
- Discovery should classify and reference local sources, not iterate their items. Item content iteration is Phase 05 (aggregation).
- Event listeners must filter non-active squares immediately (O(1) squareKey lookup).
- Targeted invalidation should be the common case. Fallback invalidation is a tolerated escape hatch, not a primary design path.
- The scan state machine is the core architecture guaranteeing smooth gameplay under density. It is NOT optional.

## Risks

- `OnObjectAdded`/`OnObjectAboutToBeRemoved` fire for ALL squares globally. Without the active-square filter, the listener would become a global performance tax.
- Overusing fallback invalidation will silently turn the design back into near-full rescans.
- Missing the container-content-change gap means aggregate counts go stale after transfers without detection.
- Failing to classify corpse inventories separately will hide a major scaling source (hundreds of corpses on a single square is realistic).
- Using `getObjects()` without filtering for `getContainerCount() > 0` will needlessly iterate walls, floors, and non-container decorations.
- Not implementing budgeted scanning would make the mod unusable in late-game corpse pile scenarios.

## Exit criteria

- Square discovery logic uses the correct per-type enumeration APIs (`getWorldObjects`, `getStaticMovingObjects`, `getObjects` + containerCount filter).
- Discovery is time-budgeted via `ProxScanner.onTick()` with object-granularity resume.
- Invalidation reasons are explicit, countable, and the event listeners filter by active-square membership.
- The container-content-change gap is acknowledged and a mitigation strategy is chosen.
- A reviewer can tell which events cause full rebuilds versus targeted dirties.
- Dense neighborhoods never cause a frame spike — the scanner yields within `budgetMs`.
