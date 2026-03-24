# Phase 00: Fork and Scope

## Goal

Create a clean maintained project identity and lock the problem boundary before any code exists.

## Why this phase matters

The Workshop original and fixed fork already collide on the same internal mod id. If the maintained project starts by inheriting that identity, operational ambiguity is built in from day one.

## Decisions to lock

- New internal mod id for the maintained project (not `ProximityInventory`).
- New project folder under `GameMods/PZMods`.
- New deployment target under `Zomboid/mods`.
- Single-player only for v1.
- Same-Z current square plus 8 adjacent squares only. Same-Z means same floor level. Stacked containers on the same tile (shelves, crates floor-to-ceiling) are all within one square.
- Included nearby source types: furniture containers (including multi-container objects like double-door fridges), corpse inventories (`IsoDeadBody`), and loose floor items (`IsoWorldInventoryObject`).
- Deferred features: vehicles, nested containers, multiplayer, cross-floor reach.
- Build without ZombieBuddy in v1.
- All discovery and aggregation work must be time-budgeted via `Events.OnTick` so that dense neighborhoods never cause frame spikes (budgeted scanning).
- Require source-truth references for each implementation module before coding starts.
- Integration approach: use `OnRefreshInventoryWindowContainers` as the primary extension point, not broad UI monkey-patches.

## Deliverables

| # | Deliverable | File/artifact |
|---|-------------|---------------|
| 1 | mod.info with unique id | `media/mod.info` (placeholder, not yet functional) |
| 2 | Project folder structure | `ProximityInventoryLocal/` with `media/lua/client/`, `media/lua/shared/`, `planning/` |
| 3 | Planning documents | All phase plans, goals, codebase-truth-reference |
| 4 | Workshop collision analysis | Documented in this file |
| 5 | .gitignore and initial commit | Repo initialized |

## Detailed tasks

1. Choose the maintained project name and internal id.
2. Record why `ProximityInventory` cannot be reused safely — `ZomboidFileSystem.activeFileMap` override logic means same-id mods silently replace each other's files.
3. Create the planning workspace and seed documents.
4. Define v1 scope and explicit non-goals.
5. Define the escalation path for deferred features.
6. Define success metrics that future phases must satisfy.
7. Record the initial no-ZombieBuddy posture and the conditions that would justify changing it.
8. Record the source files that establish mod loading and file override behavior.
9. Create skeleton `mod.info` with unique id to prove the identity is established.

## Grounding references

- `PZCodebase/Java/source/zombie/ZomboidFileSystem.java` — `getAllModFolders(...)`, `loadMods(...)`, `loadMod(...)`, `activeFileMap`. Confirms duplicate files override earlier ones; `mod.info` and `poster.png` handled specially.
- `PZCodebase/Lua/client/ISUI/ISInventoryPage.lua` — `OnRefreshInventoryWindowContainers` event fires at 4 stages (`"begin"`, `"beforeFloor"`, `"buttonsAdded"`, `"end"`) during `refreshBackpacks()`. This is the canonical mod extension point for inventory integration.
- Workshop fork analysis: the archived fork at `3669550831_ProximityInventory_B42_15_Fixed/` patches only 4 vanilla functions (`ISInventoryPage:onBackpackRightMouseDown`, `ISInventoryPage:onBackpackMouseDown`, `ISCraftingUI:getContainers`, `ISInventoryPaneContextMenu.getContainers`). The real conflict source is its synthetic `ItemContainer("proxInv")` that copies all items, requiring crafting deconfliction.

## Tests for this phase

| # | Test | Method |
|---|------|--------|
| 1 | `mod.info` exists and contains a unique id not equal to `ProximityInventory` | File existence + grep |
| 2 | No Lua file in this project has the same path as a vanilla PZ Lua file | Path comparison script against `PZCodebase/Lua/` |
| 3 | Planning documents index is complete and all linked files exist | Link checker on `README.md` |
| 4 | `.gitignore` excludes runtime artifacts | File content check |

## Risks

- Reusing the old id would cause `activeFileMap` collisions — silent file override, not a clean error.
- Leaving scope fuzzy would pull vehicles and multiplayer into the first implementation by drift.
- Failing to define non-goals would encourage premature engine-level work.

## Exit criteria

- The maintained project has a distinct identity with a unique mod id.
- Scope is explicit enough that later phases can reject feature creep.
- A future contributor can tell what the project is not trying to solve yet.
- The skeleton file structure exists and the planning documents are committed.
