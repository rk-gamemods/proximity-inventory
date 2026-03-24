# Phase 09: Benchmark and Edge-Case Verification

## Goal

Prove that the bounded cache design actually behaves the way the architecture promises under ugly real scenarios.

## Core principle

This project should not trust “it feels fine.” It needs repeatable dense local tests that stress corpse piles, floor clutter, blocked adjacency, and UI refresh behavior.

## Test classes

- Dense corpse pile on one square.
- Dense loose floor-item pile across the 9-square neighborhood.
- Container-heavy base with many reachable nearby world containers.
- Blocked adjacent squares separated by walls or doors.
- Movement across square boundaries through dense areas.
- Standing still with repeated UI interaction.

## Detailed tasks

1. Define benchmark scenarios and expected counters.
2. Define manual reproduction steps for each scenario.
3. Define what metrics must be captured during each run.
4. Compare observed behavior to design expectations.
5. Record regressions and decide whether they are data-model, invalidation, or integration problems.

## Required benchmark questions

- Does standing still keep neighborhood rebuild count flat?
- Does one square of movement produce one epoch transition?
- Does dense local item volume mostly affect first-query build cost rather than every subsequent query?
- Do blocked adjacent squares stay excluded consistently?
- Does the prox-view avoid rebuilding when not visible?

## Pass criteria

- No frame-driven broad rescans while standing still.
- Neighborhood rebuilds correlate to movement or explicit dirties.
- Aggregate cache hit rate becomes dominant during steady-state use.
- Dense local scenarios stay bounded to the 9-square design rather than expanding outward.
- Hook behavior remains stable alongside the chosen active mod set.
- Extreme local-density scenarios remain a small-fraction-of-a-second operation for steady-state queries rather than a repeated rescan problem.

## Failure interpretation guide

- Too many full rebuilds means the invalidation model is too blunt.
- High steady-state aggregate misses mean the query path is bypassing cache reuse.
- Large standing-still costs mean UI integration is triggering work too often.
- Unexpected included sources mean reachability or discovery rules are wrong.

## Exit criteria

- The team has benchmark evidence, not intuition.
- Known edge cases are documented and reproducible.
- The maintained project is ready to move from planning into implementation with measurable guardrails.

## Grounding references

- `PZCodebase/Java/source/zombie/characters/IsoPlayer.java` and `PZCodebase/Lua/server/XpSystem/XpUpdate.lua` ground the existence and use of `OnPlayerMove` as a measurable movement trigger.
- `PZCodebase/Java/source/zombie/Lua/LuaEventManager.java` grounds the event names used in invalidation planning.
