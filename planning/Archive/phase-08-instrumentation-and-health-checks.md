# Phase 08: Instrumentation and Health Checks

## Goal

Make the system measurable enough to tune and debug without guessing.

## Core principle

If the mod cannot explain its own inclusion decisions, cache behavior, rebuild costs, and frame-budget compliance, it is not ready for performance claims.

**DRY rule:** Counter definitions live here. Other phases reference these counters but do not define their own. `ProxCounters` is the single module for runtime metrics.

## Critical timer limitation

The best timer available in PZ Lua is `getTimestampMs()` which calls `System.currentTimeMillis()` — **millisecond wall-clock precision only**. There is no microsecond or nanosecond timer exposed to Lua.

**Implications:**
- Operations completing in <1ms (most cache lookups, single-container queries) will read as 0ms.
- Only aggregate builds over large source sets, full neighborhood rebuilds, and discovery scans are reliably measurable.
- For micro-benchmarking fast operations, use **batch timing**: run the operation N times, measure total with `getTimestampMs()`, divide.
- Submillisecond per-call profiling requires ZombieBuddy (`System.nanoTime()` via Java). This is the strongest argument for the ZombieBuddy escalation path.

**Available timer functions (from `LuaManager.java`):**

| Function | Returns | Use |
|----------|---------|-----|
| `getTimestampMs()` | ms (long) | Real-time performance measurement |
| `getTimestamp()` | seconds (long) | Coarse timestamps |
| `getTimeInMillis()` | ms (long) | Identical to getTimestampMs |
| `getGametimeTimestamp()` | seconds (long) | In-game time (affected by game speed) |

Use `getTimestampMs()` for all profiling.

## Detailed tasks

1. Define startup health output.
2. Define runtime counters (always-on, cheap).
3. Define timing capture for expensive paths (ms-resolution).
4. Define batch-timing helpers for fast operations.
5. Define debug dump format for current state.
6. Define a profiling report format.
7. Define always-on vs opt-in tiers.
8. Define off-game test harness profiling (can use `os.clock()` for higher resolution if using standalone Lua).

## Startup health checks should report

```lua
-- Example output:
-- [ProxInventory] v1.0 loaded
-- [ProxInventory] Mode: singleplayer
-- [ProxInventory] Sources: furniture=ON, corpses=ON, worldItems=ON, vehicles=OFF
-- [ProxInventory] Hooks: OnRefreshInventoryWindowContainers=OK, OnObjectAdded=OK, OnObjectAboutToBeRemoved=OK
-- [ProxInventory] Monkey-patches: 0
-- [ProxInventory] Profiling: tier0 (counters always-on)
```

## Profiling tiers

### Tier 0: Always-on cheap counters (zero overhead)

```lua
ProxCounters = {
    -- Spatial (Phase 02)
    neighborhoodRebuilds = 0,

    -- Discovery/Scanner (Phase 03)
    targetedDirties = 0,
    fallbackDirties = 0,
    discoveryScans = 0,
    eventFilterHits = 0,        -- events on active squares
    eventFilterMisses = 0,      -- events on non-active squares (discarded)
    scanCompletions = 0,        -- successful scan completions
    scanCancels = 0,            -- scans cancelled by new epoch
    scanTicksTotal = 0,         -- total ticks spent scanning (sum across all scans)
    scanBudgetOverruns = 0,     -- ticks where scanner exceeded budgetMs (should be 0)

    -- Aggregation (Phase 05)
    aggregateBuilds = 0,
    aggregateCacheHits = 0,
    aggregateCacheMisses = 0,

    -- Density tracking
    worstItemCountObserved = 0,
    worstSourceCountObserved = 0,
    worstScanTicksObserved = 0, -- most ticks a single scan took to complete
}
```

Cost: incrementing integers. Always safe. No opt-in needed.

### Tier 1: Operation timers (opt-in, ms-resolution)

Measurable operations (>1ms under hostile density):

| Operation | When it's expensive | Measurable at ms? |
|-----------|--------------------|--------------------|
| `NeighborhoodRebuild` | Always cheap (9 canReachTo calls) | Borderline — may read 0ms |
| `SquareDiscovery` | Dense square (100+ objects) | Yes, under density |
| `AggregateCountBuild` | 100K+ items across sources | Yes |
| `ScanTotalDuration` | Dense neighborhood across multiple ticks | Yes (ticksElapsed × ~budgetMs) |
| `ProxViewBuild` | Many containers to inject as buttons | Borderline |
| `TransferResolution` | Many sources to iterate | Borderline |

For borderline operations, use batch timing:
```lua
function batchTime(fn, iterations)
    local startMs = getTimestampMs()
    for i = 1, iterations do fn() end
    local totalMs = getTimestampMs() - startMs
    return totalMs / iterations  -- average ms per call
end
```

### Tier 2: Snapshot reports (on-demand)

Report should answer:
1. Is the lag actually inside our mod?
2. If yes, which operation is hottest?
3. Is the cost from rebuild frequency, per-build density, or bad cache reuse?
4. Did the latest optimization help?

Report format:
```
=== ProxInventory Profiling Report ===
Uptime: 3600s
Epoch: 142
Current square: 5023_3847_0
Active squares: 7

Counters:
  Neighborhood rebuilds: 142
  Targeted dirties: 38
  Fallback dirties: 2
  Aggregate builds: 56
  Aggregate cache hits: 1847
  Aggregate cache miss ratio: 2.9%

Scanner:
  Scan completions: 142
  Scan cancels: 3
  Avg ticks per scan: 1.2
  Worst ticks for single scan: 5
  Budget overruns: 0
  Budget ms: 3

Timing (last 60s):
  Aggregate build: avg=3ms, max=12ms, count=4
  Square discovery: avg=1ms, max=4ms, count=28
  Neighborhood rebuild: avg=0ms, max=1ms, count=6

Density:
  Worst item count: 8432
  Worst source count: 47
  Current item count: 2341
  Current source count: 23
```

## Off-game test harness profiling

Standalone Lua (outside PZ) has `os.clock()` which returns seconds with higher precision (typically microsecond on modern systems). The off-game test harness should:

- Use `os.clock()` for timing, not `getTimestampMs()`.
- Produce the same report format as the live runtime.
- Support batch-timing for fast operations.
- Be the primary profiling environment for algorithmic optimization.

## Deliverables

| # | Deliverable | File |
|---|-------------|------|
| 1 | ProxCounters module (always-on tier 0) | `media/lua/shared/ProxInventory/ProxCounters.lua` |
| 2 | ProxProfiler module (opt-in tier 1 + tier 2 reports) | `media/lua/shared/ProxInventory/ProxProfiler.lua` |
| 3 | Startup health check function | `media/lua/client/ProxInventory/ProxInit.lua` |
| 4 | Profiling report generator | Part of ProxProfiler |
| 5 | Batch-timing helper | Part of ProxProfiler |
| 6 | Debug dump function (current state snapshot) | Part of ProxProfiler or ProxState |
| 7 | Off-game profiling wrapper using `os.clock()` | `test/ProxTestProfiler.lua` |

## Tests for this phase

| # | Test | Method | Pass criteria |
|---|------|--------|---------------|
| 1 | Counters increment correctly | Off-game: trigger 5 rebuilds, check counter | neighborhoodRebuilds == 5 |
| 2 | Counter increment is O(1) | Off-game: increment 1M times, measure | Negligible total time |
| 3 | Timer captures non-zero for expensive op | Off-game: build aggregate over 100K mock items | buildDurationMs > 0 |
| 4 | Timer captures 0 for trivial op | Off-game: time a single table lookup | Duration == 0 (expected, not a bug) |
| 5 | Batch timer produces non-zero average | Off-game: batch-time 10000 lookups | Average > 0 |
| 6 | Profiling report generates valid output | Off-game: run scenario, generate report | Report contains all expected sections |
| 7 | Startup health prints all expected lines | Off-game: mock init sequence | All health check lines present |
| 8 | Debug dump includes current state | Off-game: populate state, dump | Epoch, square keys, source counts visible |
| 9 | Off-game profiler uses os.clock | Off-game test harness | Timer calls use os.clock, not getTimestampMs |
| 10 | Counters survive across epochs | Off-game: bump epoch, check counters | Counters persist, not reset |

## Grounding references

- `PZCodebase/Java/source/zombie/Lua/LuaManager.java` — `getTimestampMs()` at line ~7705, returns `System.currentTimeMillis()`. `getTimestamp()` returns seconds. `getTimeInMillis()` is identical to `getTimestampMs()`.
- `PZCodebase/Lua/client/ISUI/ISInventoryPage.lua` — UI rebuilds are real and expensive enough to justify instrumentation around rebuild triggers.
- `ZombieBuddy/README.md` — Java runtime access would provide `System.nanoTime()` for nanosecond profiling. Explicitly deferred until Lua instrumentation proves insufficient.
- `ProxiCraft/PerformanceProfiler.cs` — conceptual model for tiered profiling: always-on counters, opt-in detailed timers, and snapshot reports.
- `ProxiCraft/FlightRecorder.cs` — diagnostic breadcrumbs concept. In Lua, this is simply ordered log entries with operation names and timestamps.

## Instrumentation posture

- Counters are always on. Period. They cost nothing.
- Timers are opt-in because they add `getTimestampMs()` calls to hot paths.
- Reports are on-demand and should be triggerable from a debug console command or sandbox option.
- Millisecond resolution is a known limitation. Accept it for live runtime; use `os.clock()` for off-game tests.
- The strongest argument for ZombieBuddy v2 is if ms-resolution proves insufficient to diagnose real performance problems.

## Risks

- Too little instrumentation will make optimization blind.
- Too much always-on logging will become its own performance problem (but counters are safe).
- Millisecond timer resolution cannot catch sub-ms spikes — this is an accepted limitation.
- Missing reason codes in logs will make strict reachability bugs hard to diagnose.

## Exit criteria

- The mod can produce a profiling report that identifies the hottest operations.
- Standing-still vs movement behavior is measurably different via counters.
- Performance claims are tied to actual counters and timings, not intuition.
- The timer limitation is documented and the ZombieBuddy escalation criterion is clear.
