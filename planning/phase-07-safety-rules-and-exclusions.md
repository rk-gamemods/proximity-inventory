# Phase 07: Safety Rules and Exclusions

## Goal

Prevent scope creep and hidden correctness traps by making exclusions explicit.

## In-scope rules

- Same-Z neighborhood only.
- Current square plus 8 adjacent squares only.
- Strict reachability required.
- Nearby source types: world containers, corpse inventories, loose floor/world items.
- Single-player only in v1.

## Out-of-scope rules

- Vehicles.
- Nested containers in nearby world containers.
- Cross-floor reach.
- Multiplayer support.
- Whole-room or whole-building proximity.

## Detailed tasks

1. Record every exclusion in code-level configuration or constants, not just in docs.
2. Add guardrails so unsupported source types are skipped cleanly.
3. Add multiplayer disable behavior early instead of as a late bolt-on.
4. Add explicit logs for why a source category is not supported.
5. Define future expansion gates for each excluded feature.

## Why these exclusions matter

Each excluded feature expands either:

- spatial scope
- invalidation complexity
- source graph complexity
- compatibility surface
- or all of the above

## Recommended future gates

Do not revisit an excluded feature until:

- the bounded v1 path is implemented
- instrumentation exists
- dense local benchmarks are passing
- the maintained hook list is stable

## Grounding references

- `PZCodebase/Lua/shared/Util/AdjacentFreeTileFinder.lua` and `PZCodebase/Lua/shared/luautils.lua` provide the behavioral baseline for same-Z and strict local reach rules.
- `PZCodebase/Java/source/zombie/ZomboidFileSystem.java` provides the grounding for why identity, packaging, and override safety must be treated as first-class concerns.

## Risks

- Quietly including unsupported source classes will create confusing partial behavior.
- Weak multiplayer disable behavior will produce support issues immediately.
- Treating vehicles or nested containers as “small additions” will understate their complexity.

## Exit criteria

- Exclusions are explicit and enforced.
- Unsupported cases fail predictably and visibly.
- Future contributors can tell what must happen before scope expands.
