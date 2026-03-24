# Phase 05: Item Count Acceleration

## Goal

Make repeated nearby item-type lookups cheap enough that crafting and other availability checks do not degrade into repeated local rescans.

## Core design principle

Use lazy aggregate counts keyed to the current neighborhood epoch.

## Why this phase matters

The 9-square cap makes spatial work bounded, but a single square can still contain a huge number of items through corpse piles and floor clutter. This phase prevents repeated local-item scans from dominating runtime while the player stands still.

## Detailed tasks

1. Define the aggregate-count map shape.
2. Define when aggregate counts are built.
3. Define when aggregate counts are invalidated.
4. Define how counts are updated for targeted local changes.
5. Decide whether v1 uses full rebuild on dirty or supports partial source-level delta updates.
6. Define debug counters for build cost and hit rate.

## Recommended implementation posture

Start with full lazy rebuild per dirty epoch, not partial delta maintenance.

Reason:

- The working set is bounded.
- Full local rebuild is simpler and easier to reason about.
- Partial delta logic is easy to get wrong and should only be added if profiling proves necessary.
- The target density is high enough that aggregate build logic itself must be treated as a hot path and instrumented aggressively.

## Aggregate structure

Suggested fields:

- `aggregateCountsByType[type] = quantity`
- optional per-source contribution records for debugging
- `builtEpoch`
- `buildDurationMs`
- `sourceCountAtBuild`
- `itemCountAtBuild`

## Query flow

- first query after invalidation pays the local aggregation cost
- subsequent queries in the same epoch are O(1) average lookups by type

## Metrics to capture

- aggregate build count
- aggregate cache hit count
- aggregate cache miss count
- average local item count processed per build
- worst-case build duration
- worst-case items-per-source and sources-per-epoch
- aggregate build throughput in items processed per millisecond

## Grounding references

- `PZCodebase/Lua/shared/Items/ItemUtils.lua` demonstrates that baseline container enumeration is iterative and object-based.
- `PZCodebase/Lua/client/ISUI/ISInventoryPage.lua` reinforces that unnecessary rebuilds will amplify downstream UI refresh work.

## Top-end performance requirement

- Assume 100,000+ items across 100+ nearby sources as the hostile target scenario.
- Design for the steady-state query path to stay near O(1) average for item availability after the first aggregate build in an epoch.
- Any algorithm that repeatedly scans all local items per query should be treated as a failure mode, not an acceptable baseline.

## Risks

- Eager aggregate rebuilding on every event will waste work.
- Partial delta logic too early will create correctness bugs and hard-to-debug drift.
- Failing to expose hit and miss counts will make the optimization impossible to evaluate honestly.

## Exit criteria

- The team can explain exactly when aggregate counts are built and discarded.
- Repeated `has item nearby` style checks are no longer designed as repeated source walks.
- The implementation path is simple enough to validate before any micro-optimizations.
