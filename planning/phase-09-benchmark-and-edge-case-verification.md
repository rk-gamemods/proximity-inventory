# Phase 09: Benchmark and Edge-Case Verification

## Goal

Prove that the bounded cache design actually behaves the way the architecture promises under ugly real scenarios.

## Core principle

This project should not trust "it feels fine." It needs repeatable dense local tests that stress corpse piles, floor clutter, blocked adjacency, UI refresh behavior, and **frame-budget compliance**.

**Efficiency-first:** Benchmarks must specifically verify that the budgeted scanner never causes a frame spike. The key metric is not just "how fast" but "did any single tick exceed budgetMs?"

## Test environment strategy

### Off-game test harness (primary for algorithm verification)

A standalone Lua environment with mock objects. This is where most benchmark fixtures run because:
- Repeatable without game launch.
- Can use `os.clock()` for microsecond-resolution timing.
- Can simulate hostile density (100K+ items) without real game overhead.
- Same profiling report format as live runtime.

### In-game scenarios (secondary, for integration verification)

Manual or semi-automated test maps with specific setups. Required because:
- Validates real event timing and UI behavior.
- Tests actual `canReachTo`, `getWorldObjects`, `getStaticMovingObjects` behavior.
- Confirms crafting integration works end-to-end.
- Limited to `getTimestampMs()` (ms resolution).

## Benchmark fixture catalog

### Fixture 1: Dense corpse pile

- **Setup:** 200 corpses on a single adjacent square, each with 10-50 items = 2000-10000 items.
- **Expected:** Discovery finds 200 corpse sources. Aggregate build iterates all items once. Standing still triggers zero rebuilds.
- **Metrics:** Discovery time, aggregate build time, cache hit rate while standing still.

### Fixture 2: Dense floor clutter

- **Setup:** 5000 `IsoWorldInventoryObject` items spread across 9 squares.
- **Expected:** Discovery finds 5000 world-item sources. Each contributes 1 to aggregate. Standing still triggers zero rebuilds.
- **Metrics:** Discovery time, aggregate build time with 5000 single-item sources.

### Fixture 3: Container-heavy base

- **Setup:** 50 furniture containers across 9 adjacent squares, 100 items each = 5000 items.
- **Expected:** 50 container sources discovered. Some multi-container (e.g., double fridges). Aggregate builds correctly.
- **Metrics:** Discovery time, aggregate build time, number of backpack buttons injected.

### Fixture 4: Hostile combined density

- **Setup:** 100 corpses (30 items each) + 50 containers (100 items each) + 2000 floor items = 10000 items total.
- **Expected:** All sources classified correctly. Aggregate accurate. Standing still cost near-zero.
- **Metrics:** Total discovery time, aggregate build time, worst-case single operation time.

### Fixture 5: Extreme density stress test

- **Setup:** 100,000 items across 100+ sources (off-game only).
- **Expected:** Aggregate build completes in measurable but bounded ms. Cache queries remain O(1).
- **Metrics:** Aggregate build time, per-query time via batch timing, memory footprint.

### Fixture 6: Blocked adjacency

- **Setup:** Player surrounded by walls on 5 of 8 sides. 3 reachable squares, 5 blocked.
- **Expected:** Only 4 active squares (player + 3 reachable). Containers behind walls never appear.
- **Metrics:** Correct active square count, correct source exclusions.

### Fixture 7: Movement through dense area

- **Setup:** Player walks through 10 squares, each with 20 containers.
- **Expected:** 10 epoch transitions, 10 full neighborhood rebuilds, 10 discovery passes. No rebuild between steps.
- **Metrics:** Rebuild count == move count, no extra rebuilds, cache hit rate after each stop.

### Fixture 8: Standing still with UI interaction

- **Setup:** Player stands still, opens/closes inventory, switches tabs, crafts items.
- **Expected:** Zero neighborhood rebuilds. Zero discovery scans. Aggregate builds only if items change.
- **Metrics:** Counter deltas during interaction period.

### Fixture 9: Transfer-induced staleness

- **Setup:** Player transfers items from nearby container to inventory while standing still.
- **Expected:** If transfer hook is implemented, targeted dirty fires and aggregate rebuilds with correct new counts. If not, staleness is bounded and documented.
- **Metrics:** Aggregate accuracy after transfer, staleness window duration.

### Fixture 10: Empty neighborhood

- **Setup:** Player in open field with no nearby objects.
- **Expected:** 0 sources discovered, empty aggregate, no errors, minimal overhead.
- **Metrics:** Discovery time, number of sources, aggregate build time (should be ~0).

### Fixture 11: Budgeted scan compliance under extreme density

- **Setup:** 200 corpses on one square (50 items each = 10,000 items on one square) + 9 squares with mixed containers. Total ~15,000 items. budgetMs = 3.
- **Expected:** Scanner completes across multiple ticks. **No single tick exceeds budgetMs.** UI shows stale data during scan, then snaps to new data.
- **Metrics:** `ticksElapsed` to complete, `scanBudgetOverruns` (must be 0), per-tick wall-clock (must be ≤ budgetMs), total scan-to-ready latency in ms.

### Fixture 12: Rapid movement through dense areas

- **Setup:** Player walks quickly through 5 adjacent squares, each with 100+ corpses. Multiple epoch bumps while scans are still in progress.
- **Expected:** Each new epoch cancels the in-progress scan and starts a new one. `lastCompleteResults` always reflects the most recent fully-completed scan. `scanCancels` counter increments. No frame spikes.
- **Metrics:** `scanCancels` count, `lastCompleteResults` validity (never nil after first completion), frame time never exceeds budgetMs.

## Required benchmark questions

- Does standing still keep neighborhood rebuild count flat?
- Does one square of movement produce exactly one epoch transition?
- Does dense local item volume mostly affect first-query build cost rather than every subsequent query?
- Do blocked adjacent squares stay excluded consistently across multiple epochs?
- Does the prox-view avoid rebuilding when not visible?
- Is the aggregate cache hit ratio >95% during standing-still usage?

## Pass criteria

| Criterion | Target |
|-----------|--------|
| Standing-still rebuilds per minute | 0 (unless events fire) |
| Epoch transitions per square-move | Exactly 1 |
| Aggregate cache hit rate (standing) | >95% |
| 100K-item aggregate build time | <50ms (off-game, `os.clock()`) |
| Vanilla functions monkey-patched | 0 |
| Crafting sees nearby ingredients | Yes (automatic via backpack buttons) |
| Blocked squares leak items | Never |
| Empty neighborhood errors | None |
| **Scanner budget overruns** | **0 (no tick exceeds budgetMs)** |
| **Scan completes within N ticks** | **≤10 ticks for Fixture 11 (15K items)** |
| **Frame spike during dense scan** | **Never (stale-while-building guarantees this)** |
| **Scan cancel on rapid movement** | **Previous lastCompleteResults preserved** |

## Failure interpretation guide

| Symptom | Likely cause | Check |
|---------|-------------|-------|
| Too many full rebuilds | Invalidation too blunt, or `OnPlayerMove` used as trigger | Counter: neighborhoodRebuilds vs actual moves |
| High aggregate cache misses | Query path bypassing cache, or excessive dirty signals | Counter: aggregateCacheHits / total queries |
| Large standing-still costs | UI integration triggering rebuild, or event listener overhead | Counter: discoveryScans while standing still |
| Unexpected included sources | Reachability/discovery bug | Debug dump: active squares and source lists |
| Missing expected sources | Feature flag excluding them, or `canReachTo` returning false | Debug dump + exclusion logs |
| Frame spike during movement | Scanner not budgeted, or budget too high | Counter: scanBudgetOverruns; reduce budgetMs |
| Scan takes too many ticks | Dense area + low budget; acceptable if no frame spike | Counter: worstScanTicksObserved; consider higher budget |
| Stale data persists too long | Scan cancelled repeatedly (rapid movement) | Counter: scanCancels; player slowing down resolves naturally |

## Deliverables

| # | Deliverable | File |
|---|-------------|------|
| 1 | Off-game test harness with mock objects | `test/ProxTestHarness.lua` |
| 2 | Mock object factories (square, container, corpse, worldItem) | `test/ProxMocks.lua` |
| 3 | Fixture definitions (all 12 above) | `test/fixtures/` directory |
| 4 | Benchmark runner with profiling report output | `test/ProxBenchmark.lua` |
| 5 | In-game test scenario documentation | `planning/test-scenarios.md` |
| 6 | Pass/fail criteria checklist | Part of this document (above) |
| 7 | Budgeted scan compliance verifier (checks zero overruns) | Part of ProxBenchmark |

## Tests for this phase

| # | Test | Method | Pass criteria |
|---|------|--------|---------------|
| 1 | Fixture 1 runs without error | Off-game: 200 mock corpses | All sources discovered, aggregate correct |
| 2 | Fixture 5 meets time target | Off-game: 100K items | Aggregate build <50ms |
| 3 | Fixture 6 enforces wall blocking | Off-game: 5 walls | Only 4 active squares |
| 4 | Fixture 7 epoch count matches moves | Off-game: 10 moves | Exactly 10 epoch bumps |
| 5 | Fixture 8 zero rebuilds standing still | Off-game: 60s simulated standing | neighborhoodRebuilds == 0 |
| 6 | Fixture 10 handles empty gracefully | Off-game: no objects | Zero sources, no errors |
| 7 | Cache hit ratio meets target | Off-game: fixture 4 + 1000 availability queries | Hit rate >95% |
| 8 | Profiling report generates for each fixture | Off-game: all fixtures | Each produces valid report |
| 9 | In-game: crafting sees nearby | In-game with fixture 3 setup | Recipes available |
| 10 | In-game: wall blocks container | In-game with wall between player and crate | Crate NOT in loot window |
| 11 | Fixture 11: zero budget overruns | Off-game: 15K items, budgetMs=3 | scanBudgetOverruns == 0, all ticks ≤ budgetMs |
| 12 | Fixture 11: scan completes within tick limit | Off-game: 15K items | ticksElapsed ≤ 10 |
| 13 | Fixture 12: rapid movement preserves stale data | Off-game: 5 rapid moves during active scans | lastCompleteResults never nil after first completion |
| 14 | Fixture 12: scan cancels counted | Off-game: 5 rapid moves | scanCancels ≥ 3 |

## Grounding references

- `PZCodebase/Java/source/zombie/characters/IsoPlayer.java` — `OnPlayerMove` fires on `isJustMoved()` every frame while moving, NOT per square change. Confirms that epoch counting must use square-reference comparison.
- `PZCodebase/Java/source/zombie/Lua/LuaEventManager.java` — event names for invalidation testing.
- `PZCodebase/Java/source/zombie/Lua/LuaManager.java` — `getTimestampMs()` returns `System.currentTimeMillis()` (ms precision). Off-game harness uses `os.clock()` for higher precision.
- `PZCodebase/Lua/client/ISUI/ISInventoryPage.lua` — `OnRefreshInventoryWindowContainers` event lifecycle for integration testing.

## Exit criteria

- All 12 benchmark fixtures can run off-game with mock objects.
- At least fixtures 1-6, 8, 10, and 11 pass with documented metrics.
- **Fixture 11 (budgeted scan compliance) passes with zero budget overruns.**
- The profiling report can be generated for every fixture run.
- Known edge cases are documented and reproducible.
- The maintained project is ready to move from planning into implementation with measurable guardrails.
