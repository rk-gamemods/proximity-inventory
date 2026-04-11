# Implementation Decisions Log

Decisions made during autonomous implementation, grounded in goals-overview.

## D1: Module creation order — dependency-first, not phase-first

**Decision:** Created ProxConfig (Phase 07) and ProxCounters (Phase 08) first, before Phase 01 modules, because they are dependencies of everything else.

**Justification:** DRY rule: "feature flags defined in ProxConfig.lua and only in ProxConfig.lua." Creating it first avoids forward-declaration hacks. The plan's phase numbering is pedagogical, not a dependency order.

---

## D2: Option B for UI integration — individual containers as backpack buttons

**Decision:** Each discovered `ItemContainer` (furniture and corpse) is injected as its own backpack button via `OnRefreshInventoryWindowContainers` at the `"buttonsAdded"` stage.

**Justification:** Goals-overview says "Integration should be additive and as narrow as practical" and "The authoritative model should be concrete sources and cached metadata, not a synthetic merged container." Option B achieves zero monkey-patches and automatic crafting integration because both `RecipeManager` and `CraftRecipeManager` read from backpack buttons natively. The plan explicitly recommends Option B.

---

## D3: Hook stage — `"buttonsAdded"` not `"beforeFloor"`

**Decision:** Integration listener runs at `"buttonsAdded"` stage, after vanilla completes all its own buttons.

**Justification:** Minimizes interference with vanilla's discovery flow. At `"buttonsAdded"`, vanilla's complete backpack list is finalized and we append. The plan lists both as viable; `"buttonsAdded"` is strictly safer.

---

## D4: Only inject when scan.status == "ready"

**Decision:** The integration listener only injects nearby container buttons when the scan is complete and matches the current epoch. During scanning, the loot window shows only vanilla containers.

**Justification:** Goals-overview: "Deterministic behavior beats convenience hacks." Injecting stale buttons from a previous location would show incorrect nearby containers for a few frames. Instead, nearby containers "appear" 2-4 frames after the player stops, which is invisible in practice. The scan completes quickly for normal density (1 tick for <1000 objects).

---

## D5: dirtyUI after scan completion

**Decision:** When the scanner completes, `ProxInit.onTick` calls `ISInventoryPage.dirtyUI()` to trigger a vanilla refresh, which fires `OnRefreshInventoryWindowContainers` again with the new data.

**Justification:** Without this, new nearby containers wouldn't appear until the next natural refresh trigger (next square/direction change). `dirtyUI()` is a vanilla function call, not a monkey-patch. It causes vanilla to re-run its own refresh cycle.

---

## D6: Floor items — skip synthetic container in v1

**Decision:** World items (`IsoWorldInventoryObject`) are discovered and tracked in `SquareState.worldItems` and counted in aggregates, but NOT injected as backpack buttons. No synthetic floor container is created.

**Justification:** Goals-overview non-goals: "Full engine rewrites or speculative Java patching before profiling justifies it." Vanilla already creates a floor container from nearby world objects. Floor items near the player are typically few. Creating a synthetic container would add complexity with marginal benefit. Deferred to v2 after in-game validation of what vanilla's floor container already covers.

---

## D7: Direction change — do NOT rebuild neighborhood

**Decision:** Neighborhood is rebuilt only on square change, not on facing direction change.

**Justification:** Goals-overview: "Efficiency-first, always." Reachability (`canReachTo`) is based on square geometry (walls, doors), not player facing direction. Rebuilding on direction change would add unnecessary work with zero behavioral difference.

---

## D8: No transfer hook — periodic staleness check deferred to v2

**Decision:** Item transfer detection via monkey-patching `ISInventoryTransferAction:perform()` is not implemented. A periodic staleness check (comparing item counts) is planned but deferred.

**Justification:** Goals-overview: "Low conflict is a hard requirement." A transfer hook requires patching `ISInventoryTransferAction`, which other mods also patch. For v1, the aggregate invalidation path (epoch bump on square change, `forceRescan` on object add/remove events) is sufficient. Item count drift within containers while standing still is a display-only issue resolved by the next square change or manual inventory interaction.

---

## D9: Budget check frequency — every 50 objects

**Decision:** `ProxConfig.OBJECTS_PER_BUDGET_CHECK = 50`. Budget is checked after every 50 objects within a square, plus between squares.

**Justification:** Checking `getTimestampMs()` on every single object adds overhead that exceeds the savings for small squares. 50 is a practical batch size: for a 200-corpse square, budget is checked 4 times per square pass. For normal squares (5-20 objects), zero budget checks occur within the square (only between squares).

---

## D10: Event handlers use closure-based state references

**Decision:** `ProxEvents.createHandlers()` and `ProxIntegration.createHandler()` receive accessor closures (`stateRef`, `configRef`, `countersRef`) rather than direct table references.

**Justification:** PZ event listeners are registered at startup and persist for the session. Using closures allows the state to be initialized lazily (after multiplayer check) while keeping event registration clean. If state initialization fails, the closures return nil and handlers bail out harmlessly.

---

## D11: Scan state machine — discovery only, aggregation is lazy

**Decision:** The scanner's tick budget handles only discovery (enumerating objects). Aggregation (counting items inside containers) is lazy and triggered by the first query after scan completion.

**Justification:** Goals-overview: "Lazy evaluation." Most frames, aggregation is never needed — the player just has the loot window open. Aggregation is only needed when checking "does nearby have item X?" (crafting queries). Making aggregation lazy avoids wasting budget on work that may never be consumed. If aggregation proves slow under density, it can be migrated into the scanner loop later (Phase 05 plan already accounts for this).

---

## D12: Test with Lua 5.4, target Kahlua (Lua 5.1 subset)

**Decision:** Off-game tests run under Lua 5.4 (installed via winget) but code is written for Lua 5.1 compatibility (no goto, no bitwise operators, # for length, `pairs`/`ipairs`).

**Justification:** PZ uses Kahlua which implements a Lua 5.1 subset. The test code uses only 5.1-compatible constructs. Lua 5.4 is backward-compatible with 5.1 for the features we use. Using `os.exit()` and `os.clock()` in tests is fine since those are standard library functions available in both.

---

## D13: IsoDirections enum — QA critical fix

**Decision:** `ProxNeighborhood.DIRECTIONS` changed from integer array `{0,1,...,7}` to `IsoDirections` enum references (`IsoDirections.N`, `IsoDirections.NW`, etc.). Initialization deferred to `ProxNeighborhood.init()` called from `ProxInit.onGameStart`.

**Justification:** QA audit revealed `IsoGridSquare.getAdjacentSquare()` takes `IsoDirections` Java enum objects, not raw integers. Every vanilla Lua callsite uses `IsoDirections.N/S/E/W` etc. Using ints would produce nil for all adjacent squares in-game, breaking the entire neighborhood system. Deferred init is needed because `IsoDirections` global doesn't exist until PZ's Java-Lua bridge is loaded.

---

## D14: Vanilla duplication — deduplicate, don't replace

**Decision:** `ProxIntegration` now deduplicates against vanilla's already-added backpack buttons at `"buttonsAdded"` stage. We compare `ItemContainer` references: if a container is already in `inventoryPage.backpacks[n].inventory`, we skip it.

**Justification:** QA audit revealed vanilla's `refreshBackpacks()` already discovers ALL containers on the same 3x3 grid we scan. Without dedup, our mod would create duplicate buttons for every container. The dedup approach preserves our ability to inject containers vanilla misses (e.g., due to vanilla's animal corpse `break` bug that prematurely exits the static moving objects loop). Core v1 value is the data/query/aggregation layer, not UI injection.

---

## D15: OnGameStart instead of OnGameBoot

**Decision:** Mod initialization moved from `Events.OnGameBoot` to `Events.OnGameStart`.

**Justification:** `OnGameBoot` fires before the main menu when no world or player exists. Registering `OnTick` there causes it to fire during menus where `getSpecificPlayer(0)` returns nil. While safe (handler checks nil), it's wasteful and non-standard. `OnGameStart` fires after world load when the player exists, matching vanilla mod patterns. Also required for `ProxNeighborhood.init()` since `IsoDirections` must be available.
