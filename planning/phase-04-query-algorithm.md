# Phase 04: Query Algorithm

## Goal

Answer inventory, crafting, and transfer questions from the bounded cache model rather than from live broad rescans.

## Query classes

- View queries: what should the proximity UI show right now?
- Availability queries: does the neighborhood contain item X or enough of item X?
- Action queries: which concrete source should a transfer or craft consume from?

## Core design principle

The synthetic proximity view is a presentation layer. It is not the source of truth.

## Detailed tasks

1. Define the prox-view build path for UI presentation.
2. Define the item availability lookup path.
3. Define the transfer source resolution path.
4. Define how query paths reuse the current aggregate epoch.
5. Define query behavior when the cache is dirty.
6. Define query behavior when no nearby sources exist.

## UI query policy

- Build the visible proximity view only when the proximity tab is explicitly selected or opened.
- Use cached source references as input.
- Keep the UI layer lightweight enough that closing and reopening the tab does not mutate source truth.

## Availability query policy

Preferred order:

1. If current aggregate counts are valid, answer from them.
2. If aggregate counts are not built for this epoch, build them once.
3. If a narrow source-specific answer is cheaper than a full aggregate build for a given path, use the narrow scan and memoize the result.

## Action query policy

Transfers and crafting should resolve to concrete sources using stable priority rules.

Suggested tie-breaker order:

- player-adjacent and reachable source
- deterministic source ordering within the neighborhood
- stable item-source ordering to avoid confusing flicker or source hopping

## Grounding references

- `PZCodebase/Lua/client/ISUI/ISInventoryPage.lua` confirms that visible inventory state is rebuilt through `refreshBackpacks()` and `ISInventoryPage.dirtyUI`, which is exactly why the prox view must remain presentation-only.
- `PZCodebase/Lua/shared/Items/ItemUtils.lua` shows the baseline shape of container-list queries for player inventory flows.

## Performance posture

- Query paths should avoid sorting unless the user-visible output actually needs ordering.
- Repeated availability checks should become hash lookups against the current aggregate epoch, not repeated walks over every item in nearby sources.

## Risks

- Treating the prox-view as source truth will reintroduce sync bugs and conflict issues.
- Rebuilding the view on every refresh regardless of visibility will waste the cache model.
- Non-deterministic source selection will make item movement feel inconsistent.

## Exit criteria

- All user-facing questions map to explicit query paths.
- The view layer is clearly separated from source truth.
- Cache reuse rules for queries are explicit enough to benchmark.
