# Phase 07: Safety Rules and Exclusions

## Goal

Prevent scope creep and hidden correctness traps by making exclusions explicit and enforced in code, not just in docs.

**Efficiency-first:** Feature flags are checked once at startup or during discovery classification, not on every query. Guards must be O(1) and compile-away (constant booleans) wherever possible.

**DRY rule:** Feature flags are defined in `ProxConfig.lua` and only in `ProxConfig.lua`. Other modules read them via `require`. No magic strings or hardcoded booleans elsewhere.

## In-scope rules

- Same-Z neighborhood only (player Z level).
- Current square plus 8 adjacent squares only (max 9).
- Strict reachability via `IsoGridSquare:canReachTo(other)`.
- Nearby source types: furniture containers (`IsoObject` with `getContainerCount() > 0`), corpse inventories (`IsoDeadBody:getContainer()`), loose floor items (`IsoWorldInventoryObject:getItem()`).
- Single-player only in v1.

## Out-of-scope rules

- **Vehicles** — `getVehicleContainer()` exists on `IsoGridSquare` but vehicle parts have complex multi-container structures (engine, trunk, glove box, etc). Scope explosion.
- **Nested containers** — bags inside nearby containers. Traversing these recursively creates unbounded depth.
- **Cross-floor reach** — different Z-levels. `canReachTo` enforces same-Z.
- **Multiplayer** — sync, permission, server authority. Fundamentally different architecture.
- **Whole-room or whole-building** — scope beyond 9 squares.

## Detailed tasks

1. Create a `ProxConfig.lua` module with explicit constants and feature flags.
2. Add source-type guards in discovery: skip objects that don't match in-scope types.
3. Add multiplayer detection that disables the mod early and logs the reason.
4. Add vehicle-on-square detection that logs a skip reason for diagnostics.
5. Add Z-level guard in neighborhood builder (redundant with `canReachTo` but explicit).
6. Define future expansion gates for each excluded feature.

## Configuration constants

```lua
ProxConfig = {
    -- Spatial
    MAX_NEIGHBORHOOD_SQUARES = 9,
    SAME_Z_ONLY = true,

    -- Source types
    INCLUDE_FURNITURE_CONTAINERS = true,
    INCLUDE_CORPSE_CONTAINERS = true,
    INCLUDE_WORLD_ITEMS = true,
    INCLUDE_VEHICLES = false,           -- v1: disabled
    INCLUDE_NESTED_CONTAINERS = false,  -- v1: disabled

    -- Scope
    MULTIPLAYER_ENABLED = false,        -- v1: singleplayer only

    -- Budgeted scanning (Phase 03)
    SCAN_BUDGET_MS = 3,                 -- max ms per OnTick for scanner (~18% of 16.6ms at 60fps)

    -- Diagnostics
    DEBUG_LOG_EXCLUSIONS = true,        -- log why sources are skipped
    PROFILING_TIER = 0,                 -- 0=counters only, 1=timers, 2=reports
}
```

## Multiplayer disable behavior

```lua
-- in ProxInit.lua
if isClient() or isServer() then
    print("[ProxInventory] Disabled: multiplayer not supported in v1")
    return  -- do not register any event listeners
end
```

This must happen at startup, not as a late check. `isClient()` and `isServer()` are standard PZ globals.

## Why these exclusions matter

Each excluded feature expands either:

- spatial scope (cross-floor, whole-building)
- invalidation complexity (vehicles move, nested containers change)
- source graph complexity (vehicle parts, bag-in-bag)
- compatibility surface (multiplayer sync)
- or all of the above

## Recommended future gates

Do not revisit an excluded feature until:

1. The bounded v1 path is implemented and stable.
2. Instrumentation (phase 08) exists and produces profiling reports.
3. Dense local benchmarks (phase 09) are passing.
4. The maintained hook list is stable and zero-conflict.

## Deliverables

| # | Deliverable | File |
|---|-------------|------|
| 1 | ProxConfig module with feature flags and constants | `media/lua/shared/ProxInventory/ProxConfig.lua` |
| 2 | Multiplayer early-exit guard in init | `media/lua/client/ProxInventory/ProxInit.lua` |
| 3 | Source-type guards in discovery | Part of ProxDiscovery.lua |
| 4 | Vehicle-skip logging | Part of ProxDiscovery.lua |
| 5 | Z-level guard in neighborhood builder | Part of ProxNeighborhood.lua |

## Tests for this phase

| # | Test | Method | Pass criteria |
|---|------|--------|---------------|
| 1 | Multiplayer detection disables mod | Off-game: mock `isClient()=true` | No event listeners registered, log message printed |
| 2 | Vehicle on square is skipped | Off-game: mock square with vehicle container | Vehicle not in discovered sources, skip logged |
| 3 | Nested container not traversed | Off-game: nearby crate contains a bag | Only crate container in sources, not bag contents |
| 4 | Different Z-level square excluded | Off-game: mock adjacent square at Z+1 | Not in activeSquares |
| 5 | Config constants are all present | Static check: require ProxConfig, check all fields | All fields exist with expected defaults |
| 6 | Config flags disable source types | Off-game: set INCLUDE_CORPSE_CONTAINERS=false, discover square with corpse | Corpse not in sources |
| 7 | Maximum 9 squares enforced | Off-game: mock scenario that could yield >9 | activeSquares count <= 9 |
| 8 | Exclusion reasons logged | Off-game: trigger exclusion, check log output | Clear reason string in log |

## Grounding references

- `PZCodebase/Lua/shared/Util/AdjacentFreeTileFinder.lua` and `PZCodebase/Lua/shared/luautils.lua` — behavioral baseline for same-Z and strict local reach rules. `canReachTo` enforces same-Z implicitly (`other.z != this.z -> false`).
- `PZCodebase/Java/source/zombie/iso/IsoGridSquare.java` — `canReachTo()` line 822: rejects different Z levels at `other.z != this.z`.
- `PZCodebase/Java/source/zombie/ZomboidFileSystem.java` — `activeFileMap` override logic confirms why identity, packaging, and override safety must be first-class concerns.
- `PZCodebase/Lua/client/ISUI/ISInventoryPage.lua` lines 1748-1756 — vanilla `refreshBackpacks()` calls `getVehicleContainer()` separately from furniture/corpse/floor discovery. Our mod explicitly skips this path.
- `isClient()` and `isServer()` — standard PZ Lua globals for multiplayer detection.

## Risks

- Quietly including unsupported source classes will create confusing partial behavior.
- Weak multiplayer disable (late check instead of early exit) will produce support issues.
- Treating vehicles or nested containers as "small additions" understates their complexity.
- Not logging exclusion reasons will make debugging mysterious "container not showing" reports much harder.

## Exit criteria

- Exclusions are explicit and enforced in code via feature flags.
- Unsupported cases (multiplayer, vehicles, nested containers, cross-Z) fail predictably and visibly with log messages.
- Future contributors can tell exactly what must happen before scope expands.
- The `ProxConfig` module is the single source of truth for all feature gates.
