# Phase 05: Item Count Acceleration

## Goal

Make repeated nearby item-type lookups cheap enough that crafting and other availability checks do not degrade into repeated local rescans.

## Core design principle

Use lazy aggregate counts keyed to the current neighborhood epoch. Aggregation itself is budget-aware — for extreme density (100K+ items), the aggregate build can be spread across ticks using the same budgeted-scan mechanism from Phase 03.

**DRY rule:** The `AggregateState` structure is defined in Phase 01. This phase defines the algorithms that populate it, not the shape itself. Discovery (Phase 03) provides the source data; this phase only reads it.

## Why this phase matters

The 9-square cap makes spatial work bounded, but a single square can still contain a huge number of items through corpse piles and floor clutter. This phase prevents repeated local-item scans from dominating runtime while the player stands still.

## Interaction with Phase 04 UI decision

If Phase 04 uses Option B (individual containers as backpack buttons), the crafting system already queries each container natively via `RecipeManager`. In that case, aggregate counts are primarily useful for:

- **Custom UI queries** — "does anything nearby have nails?" without scanning every container.
- **Optimization layer** — if crafting's container iteration is proven slow under dense scenarios via profiling.
- **Loot-all / search-all** convenience features.

If Phase 04 uses Option A (synthetic container), aggregate counts are critical for everything.

## Detailed tasks

1. Define the aggregate-count map shape (Lua table: `countsByType[fullType] = quantity`).
2. Define when aggregate counts are built: first query after epoch change or dirty flag.
3. Define when aggregate counts are invalidated: epoch bump, targeted dirty, fallback dirty.
4. Define how counts are populated: iterate all source containers' items, accumulate by `item:getFullType()`.
5. Decide v1 strategy: full lazy rebuild on dirty (NOT partial delta maintenance).
6. Define debug counters for build cost and hit rate.
7. Handle world items separately: `IsoWorldInventoryObject:getItem():getFullType()` contributes 1 to count.

## Recommended implementation posture

Start with full lazy rebuild per dirty epoch, not partial delta maintenance.

Reason:

- The working set is bounded (max 9 squares, typically <20 container sources).
- Full local rebuild is simpler and easier to reason about.
- Partial delta logic is easy to get wrong and should only be added if profiling proves necessary.
- The target density is high enough that aggregate build logic itself must be treated as a hot path and instrumented.

### Budget-aware aggregation for extreme density

Under normal conditions (a few thousand items), aggregate build completes in <5ms — within one tick's budget. Under pathological density (100K+ items), the build may exceed the frame budget. Solution:

1. **Try to build in one tick first.** If `getTimestampMs() - startMs < budgetMs` after iterating all sources, done.
2. **If budget exhausted mid-build**, save progress (source index, partial counts) and resume next tick.
3. While the aggregate is "building", queries return the previous aggregate (same stale-while-building pattern as Phase 03 scanning).
4. This is the **same `ProxScanner` OnTick loop** — aggregation is the final step after discovery completes. The scanner drives both phases sequentially within the same budget.

This means the scan state machine from Phase 03 has an implicit aggregation phase at the end:
```
idle → scanning(discovery) → scanning(aggregation) → ready
```

## Aggregate build algorithm

```lua
function buildAggregateCounts(proxState)
    local startMs = getTimestampMs()
    local counts = {}
    local totalItems = 0

    for _, source in pairs(proxState.sources) do
        if source.sourceType == "worldItem" then
            local fullType = source.ref:getFullType()
            counts[fullType] = (counts[fullType] or 0) + 1
            totalItems = totalItems + 1
        else
            -- source.ref is an ItemContainer
            local items = source.ref:getItems()
            for i = 0, items:size() - 1 do
                local item = items:get(i)
                local fullType = item:getFullType()
                counts[fullType] = (counts[fullType] or 0) + 1
                totalItems = totalItems + 1
            end
        end
    end

    proxState.aggregate.countsByType = counts
    proxState.aggregate.totalItemCount = totalItems
    proxState.aggregate.buildDurationMs = getTimestampMs() - startMs
    proxState.aggregate.valid = true
end
```

**Timer limitation:** `getTimestampMs()` returns millisecond-precision `System.currentTimeMillis()`. For small neighborhoods (<1000 items), the build may complete in <1ms and show as 0ms. For the hostile target (100,000+ items), the build duration is measurable at ms granularity. Submillisecond profiling requires ZombieBuddy (`System.nanoTime()`).

## Aggregate structure

The `AggregateState` structure is defined in Phase 01 (`ProxState.lua`). Summary for reference (canonical definition is Phase 01):

- `countsByType` — fullType → quantity (O(1) lookup)
- `totalItemCount`, `totalSourceCount`
- `aggregateEpoch`, `buildDurationMs`, `valid`

## Query flow

- First query after invalidation pays the local aggregation cost (the "cold" query) — or reads stale data if aggregation is still building.
- Subsequent queries in the same epoch are O(1) average lookups by type in the `countsByType` table.
- Invalidation (any dirty flag) sets `valid = false`.
- Under extreme density, aggregation itself is budgeted. Queries during build return the previous aggregate.

## Metrics to capture

These counters are defined in Phase 08 (`ProxCounters`). Aggregation contributes:

- aggregate build count (how often we pay the cold query cost)
- aggregate cache hit count (how often we answer from existing counts)
- aggregate cache miss count (same as build count, but tracked for ratio)
- totalItemCount at build time (validates the density assumption)
- totalSourceCount at build time
- buildDurationMs per build
- worst-case buildDurationMs observed
- worst-case totalItemCount observed
- aggregate budget overruns (builds that spanned multiple ticks)

## Deliverables

| # | Deliverable | File |
|---|-------------|------|
| 1 | `buildAggregateCounts(proxState)` function | `media/lua/shared/ProxInventory/ProxAggregate.lua` |
| 2 | `hasNearbyItem(proxState, fullType)` → bool, count | Part of ProxAggregate or ProxQuery |
| 3 | `invalidateAggregate(proxState)` | Part of ProxAggregate |
| 4 | Aggregate metrics counters | Part of ProxAggregate or profiling module |

## Tests for this phase

| # | Test | Method | Pass criteria |
|---|------|--------|---------------|
| 1 | Empty neighborhood yields empty counts | Off-game: no sources | countsByType is empty, totalItemCount = 0 |
| 2 | Single container counted correctly | Off-game: mock container with 5 items of type "Base.Hammer" | countsByType["Base.Hammer"] == 5 |
| 3 | Multiple containers accumulate | Off-game: 2 containers, each with 3 nails | countsByType["Base.Nails"] == 6 |
| 4 | World items counted as 1 each | Off-game: 10 worldItem sources | totalItemCount == 10 |
| 5 | Mixed types counted correctly | Off-game: 3 hammers + 7 nails across sources | Both counts correct |
| 6 | Cache hit does not rebuild | Off-game: build, query twice, check build count | buildCount == 1 |
| 7 | Dirty invalidates and forces rebuild | Off-game: build, dirty, query | buildCount == 2, correct new counts |
| 8 | Hostile density: 100,000 items | Off-game: mock 100 containers × 1000 items | Correct total, buildDurationMs recorded |
| 9 | Hostile density: 100,000 queries after build | Off-game: build once, query 100K times | All O(1), total time bounded |
| 10 | hasNearbyItem returns false for absent type | Off-game: query for type not in any source | returns false, 0 |

## Grounding references

- `PZCodebase/Lua/shared/Items/ItemUtils.lua` — demonstrates iterative container enumeration via object references.
- `PZCodebase/Lua/client/ISUI/ISInventoryPage.lua` — unnecessary rebuilds amplify downstream UI refresh (`refreshBackpacks()` cost).
- `PZCodebase/Java/source/zombie/Lua/LuaManager.java` — `getTimestampMs()` returns `System.currentTimeMillis()` (millisecond wall-clock). This is the timing primitive available in Lua.
- `PZCodebase/Java/source/zombie/inventory/ItemContainer.java` — `getItems()` returns the item list for iteration.

## Top-end performance requirement

- Assume 100,000+ items across 100+ nearby sources as the hostile target scenario.
- Steady-state query path stays at O(1) average for item availability after one aggregate build per epoch.
- Any algorithm that repeatedly scans all local items per query is a failure mode.
- At ms-resolution timing, the 100K-item aggregate build should complete in a measurable but small number of milliseconds.
- Under extreme density, the aggregate build MUST NOT freeze a frame. It uses the same time-budget mechanism as discovery (Phase 03).

## Risks

- Eager aggregate rebuilding on every event will waste work (lazy is correct).
- Partial delta logic too early will create correctness bugs.
- `getTimestampMs()` cannot measure sub-ms operations — accept this limitation and batch-time for micro-benchmarks.
- Failing to expose hit/miss counts makes the optimization impossible to evaluate.

## Exit criteria

- Aggregate counts are built lazily and invalidated explicitly.
- Repeated `has item nearby` checks are O(1) hash lookups, not repeated source walks.
- Build cost is instrumented and measurable under hostile density.
- The implementation is simple enough to validate before any micro-optimizations.
