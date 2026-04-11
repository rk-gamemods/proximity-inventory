# Phase 04: Query Algorithm

## Goal

Answer inventory, crafting, and transfer questions from the bounded cache model rather than from live broad rescans.

## Query classes

- **View queries:** what should the proximity UI show right now? (which containers are nearby)
- **Availability queries:** does the neighborhood contain item X or enough of item X? (crafting ingredient checks)
- **Action queries:** which concrete source should a transfer or craft consume from? (transfer resolution)

## Core design principle

The synthetic proximity view is a presentation layer. It is not the source of truth.

**Efficiency-first:** Query paths must never trigger unbounded work. If the scanner is still building, queries read stale data. If aggregates are invalid, they rebuild lazily — but aggregation itself is budget-aware (see Phase 05).

**DRY rule:** Query functions consume data structures defined in Phase 01 and populated by Phase 03 (discovery) and Phase 05 (aggregation). This phase defines the read paths, not the data shapes or write paths.

## Stale-while-building behavior

When the player moves into a new area, the budgeted scanner (Phase 03) begins processing squares across multiple ticks. During this window:

- **All queries read from `ScanState.lastCompleteResults`** — the data from the previous completed scan.
- The loot window shows the previous nearby containers for a few frames. This is invisible to the user — by the time they look at the inventory, the scan is complete.
- If `lastCompleteResults` is nil (first load after mod init), return empty results.
- Once the scan completes, new data is promoted and queries switch to it.

This means the UI "background loads" without disruption. The player never sees a freeze, just a brief delay before new containers appear.

## Critical architecture decision: how the UI works

PZ's inventory system is container-centric. Every tab in the loot window corresponds to an `ItemContainer`. The crafting system reads available ingredients from `ISInventoryPaneContextMenu.getContainers(character)`, which reads from the loot window's backpack buttons. This means:

**If nearby containers appear as individual backpack buttons in the loot window, crafting sees them automatically with zero additional hooks.**

There are three feasible UI approaches:

### Option A: Synthetic merged container (Workshop fork approach)
- Create one `ItemContainer("proxInv")`, copy all items into it.
- Requires `CraftingFix.lua` to patch `ISCraftingUI:getContainers` and `ISInventoryPaneContextMenu.getContainers` to remove prox container (prevents double-counting).
- Simple UI but conflicts with the "no synthetic container" design principle.

### Option B: Individual nearby containers as backpack buttons (recommended)
- Each discovered nearby `ItemContainer` (from furniture and corpses) is added as its own backpack button in the loot window via `OnRefreshInventoryWindowContainers`.
- Crafting works automatically — both `RecipeManager` and `CraftRecipeManager` read from these backpack buttons.
- No crafting deconfliction needed. No item copying.
- Challenge: floor items (`IsoWorldInventoryObject`) are not containers and cannot appear as backpack buttons. Need a synthetic "floor" container or aggregate them into the existing floor container.

### Option C: Custom UI panel
- Build a separate panel outside the inventory system.
- Maximum isolation but highest implementation cost.
- Crafting integration becomes manual.

**Recommended: Option B.** This aligns with the data model's "references not copies" principle and gives us zero-conflict crafting integration. Floor items need special handling (see below).

## Floor item strategy for Option B

`IsoWorldInventoryObject` wraps a single `InventoryItem`. These are not containers. They cannot appear as independent backpack buttons. Options:

1. **Leverage vanilla floor container.** Vanilla already creates a "floor" container from `getWorldObjects()` on the current + adjacent squares. If vanilla's floor container already includes nearby floor items, we get this for free.
2. **Create a synthetic floor aggregate.** If vanilla only includes the player's current square, create a single `ItemContainer("proxFloor")` that aggregates nearby floor items.
3. **Skip floor items in v1.** Floor items near the player are typically few. Deferring simplifies the design.

Decision should be made after testing what vanilla's floor container actually includes.

## Detailed tasks

1. Define how nearby containers are injected as backpack buttons via `OnRefreshInventoryWindowContainers`.
2. Define stale-while-building behavior: injection uses `lastCompleteResults`, not in-progress scan data.
3. Define floor item handling strategy.
4. Define the item availability lookup path using aggregate counts (delegates to Phase 05).
5. Define the transfer source resolution path — which concrete `ItemContainer` to consume from.
6. Define query behavior when the scan is in progress (return stale data).
7. Define query behavior when no nearby sources exist (empty results, not errors).

## Availability query policy

Preferred order (delegates to Phase 05 `ProxAggregate`):

1. If current aggregate counts are valid for this epoch, answer from `countsByType[itemType]`.
2. If aggregate counts are not built for this epoch, build them lazily (Phase 05 handles budget-awareness).
3. If the scanner is still building (stale-while-building), answer from the previous epoch's aggregate if available.

Both `RecipeManager` and `CraftRecipeManager` ultimately call into container-level queries. Because Option B exposes real containers as backpack buttons, the vanilla recipe-checking code handles this natively.

## Transfer source resolution

Transfers use `ISInventoryTransferAction`, which operates on a specific `ItemContainer`. Because Option B exposes individual containers, the user selects items from a specific container tab, and the transfer targets that container directly. No custom resolution needed.

For "take all nearby" or "loot all" convenience:

- Iterate discovered sources in deterministic order.
- For each source container, transfer its items to the player inventory.
- Deterministic tie-breaker: order by squareKey, then by source type, then by source index.

## Deliverables

| # | Deliverable | File |
|---|-------------|------|
| 1 | `OnRefreshInventoryWindowContainers` listener that injects nearby containers as backpack buttons | `media/lua/client/ProxInventory/ProxIntegration.lua` |
| 2 | Floor item strategy implementation | Part of ProxIntegration or separate module |
| 3 | Aggregate count query function: `hasNearbyItem(itemType) -> bool, count` | `media/lua/shared/ProxInventory/ProxQuery.lua` |
| 4 | Source resolution for "loot all" | Part of ProxQuery or ProxIntegration |

## Tests for this phase

| # | Test | Method | Pass criteria |
|---|------|--------|---------------|
| 1 | Nearby container appears as backpack button | In-game: stand next to a crate | Crate appears in loot window |
| 2 | Crafting sees nearby container ingredients | In-game: have ingredients only in nearby crate | Recipe shows as craftable |
| 3 | Moving away removes backpack button | In-game: walk far from crate | Crate disappears from loot window |
| 4 | Aggregate availability check returns correct count | Off-game: populate 3 sources with known items | hasNearbyItem returns correct total |
| 5 | Aggregate availability O(1) on cache hit | Off-game: call hasNearbyItem 1000x same epoch | All calls trivially fast (measured) |
| 6 | Stale-while-building returns previous data | Off-game: complete scan, start new scan, query during scan | Returns previous epoch's data, not empty |
| 7 | No nearby sources returns empty, not error | Off-game: empty neighborhood | hasNearbyItem returns false, 0 |
| 8 | Deterministic source ordering in loot-all | Off-game: 5 sources, loot all twice | Same order both times |
| 9 | First load with no previous data returns empty | Off-game: query before any scan completes | Returns empty results, no error |

## Grounding references

- `PZCodebase/Lua/client/ISUI/ISInventoryPage.lua` — `OnRefreshInventoryWindowContainers` fires at 4 stages: `"begin"` (clean slate), `"beforeFloor"` (after containers discovered, before floor), `"buttonsAdded"` (complete list), `"end"` (final). Lines 1556, 1790, 1797, 1890.
- `PZCodebase/Lua/client/ISUI/ISInventoryPage.lua` — `refreshBackpacks()` is the vanilla discovery routine that fires on square/direction change. Our listener hooks into the same event lifecycle.
- `PZCodebase/Lua/client/ISUI/ISInventoryPaneContextMenu.lua` — `getContainers(character)` builds crafting container list from `getPlayerInventory(playerNum).backpacks` + `getPlayerLoot(playerNum).backpacks`. Whatever appears as a backpack button is automatically available for crafting.
- `PZCodebase/Java/source/zombie/inventory/RecipeManager.java` — `IsRecipeValid(recipe, chr, item, containers)` takes `ArrayList<ItemContainer>` and iterates all items in all provided containers.
- Workshop fork `CraftingFix.lua` — patches `ISCraftingUI:getContainers` and `ISInventoryPaneContextMenu.getContainers` to remove synthetic prox container. With Option B, this patch is unnecessary.

## Performance posture

- Query paths should not sort unless user-visible output requires ordering.
- Repeated availability checks should be O(1) hash lookups against `countsByType`, not repeated walks.
- Container injection via `OnRefreshInventoryWindowContainers` only runs when vanilla triggers a refresh (square/direction change), not every frame.

## Risks

- If the mod injects too many backpack buttons (50+ nearby containers), the loot window UI becomes cluttered. May need grouping or a collapsible "Nearby" section.
- Floor item handling adds complexity; deferring for v1 is the safe option.
- The `OnRefreshInventoryWindowContainers` event exists in current PZ but is not guaranteed stable across major version updates.
- If Option B is insufficient (e.g., floor items are critical), fallback to a hybrid with a single synthetic floor container.

## Exit criteria

- Nearby containers appear correctly as backpack buttons via `OnRefreshInventoryWindowContainers`.
- Crafting integration works automatically without patching crafting functions.
- All user-facing questions map to explicit query paths with concrete API calls.
- The view layer is clearly separated from source truth.
- Cache reuse rules for queries are explicit enough to benchmark.
