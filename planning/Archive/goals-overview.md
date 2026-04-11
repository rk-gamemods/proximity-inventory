# Goals Overview

## Product goal

Build a first-party maintained proximity inventory and proximity crafting mod for Project Zomboid that preserves the convenience of ProxiCraft-style nearby access without inheriting the scaling problems and hook-conflict surface common in Workshop proximity mods.

## User-facing goals

- Nearby access should feel instant while the player is standing still.
- Nearby access must never cause visible gameplay lag, even in pathological density scenarios (corpse piles, loot explosions).
- Nearby access should be spatially strict and predictable.
- The mod should only use the player square plus the 8 immediately adjacent same-Z squares. Same-Z means same floor level. Stacked objects on a single tile (shelves, crates stacked floor-to-ceiling) are all on the same `IsoGridSquare` and are all discovered — stacking is vertical within one Z-level, not cross-floor.
- Nearby access should respect blocked edges, walls, and other reachability limits.
- Nearby sources in v1 should include world containers, corpse inventories, and loose floor/world items.
- The maintained copy should be independent of unstable Workshop ownership and duplicate-id ambiguity.

## Technical goals

- **Efficiency-first, always.** Every design decision must prioritize runtime efficiency. Lazy evaluation. Budgeted scanning. Aggressive caching. Only do work that is needed, only when it is needed, and only as much as the frame budget allows.
- **DRY and modular.** Each module owns exactly one concern. Shared data structures are defined once (Phase 01) and referenced everywhere else. Shared algorithms are implemented once and called, never copy-pasted.
- Broad-phase spatial work should be effectively O(1) because the working set is capped at 9 squares.
- **Budgeted scanning across frames.** Discovery and aggregation must be time-budgeted per frame via `Events.OnTick`, so that walking into a dense area (200 corpses, 10K+ items) never causes a frame spike. The scanner processes a configurable slice of work per tick and resumes next tick. The UI shows last-known data while the scan completes in the background. This is the primary smoothness guarantee.
- Repeated queries while standing still should reuse cache state instead of rescanning local sources every frame.
- Item-type availability checks should become O(1) average after first build in a cache epoch.
- The authoritative model should be concrete sources and cached metadata, not a synthetic merged container.
- Integration should be additive and as narrow as practical to reduce conflict risk.
- The project should be observable enough to explain why a source is or is not included.
- The design target should assume pathological local density, including 100,000+ nearby items spread across 100+ nearby sources.
- The hot path should be optimized for the top 1% worst local scenarios, not just normal play.
- Sort and search work should be minimized, deferred, or cached unless the user is actively looking at a view that needs it.

## Quality goals

- Deterministic behavior beats convenience hacks.
- Local maintainability beats Workshop compatibility theater.
- Instrumentation is required, not optional.
- Benchmarking against dense local scenarios is required before calling the mod stable.
- Low conflict is a hard requirement, not a nice-to-have.
- Simple file conflicts should not be able to break the maintained mod's core behavior.

## Non-goals for v1

- Vehicle storage support.
- Nested container traversal inside nearby world containers.
- Cross-floor or vertical reach support.
- Multiplayer support.
- Full engine rewrites or speculative Java patching before profiling justifies it.
- Premature ZombieBuddy adoption before a Lua-first profile says it is necessary.

## Why this needs a maintained local project

- The abandoned original and the fixed Workshop fork both use the same internal mod id, `ProximityInventory`.
- The reviewed fixed fork still rebuilds a synthetic nearby container during refresh and remains conflict-prone through broad UI monkey-patching.
- This feature is important enough that the project needs stable ownership, explicit goals, measurable constraints, and local reviewable code.

## Real constraints from Project Zomboid

- Lua is convenient but expensive when repeatedly walking large local item sets.
- The game can stack hundreds of corpses on a single square, each with many items.
- Stacked furniture (shelves, crates, containers piled 2-3 high) on the same tile all belong to the same `IsoGridSquare`. The `getObjects()` list is flat — vertical stacking within a floor level is not a separate spatial concern.
- Inventory/UI code is heavily modded by the Workshop ecosystem, so invasive monkey-patching creates conflict chains quickly.
- The engine exposes `OnRefreshInventoryWindowContainers` as the canonical extension point for inventory mods — this fires at 4 stages during `refreshBackpacks()` and is the intended integration surface.
- `OnPlayerMove` fires every frame while the player is moving, NOT per square change. Square-change detection must use stored-reference comparison.
- `Events.OnTick` fires once per rendered frame (unpaused). This is the correct hook for spreading work across frames (budgeted scanning). Proven by vanilla `ISSearchManager` (foraging system).
- Lua coroutines (`coroutine.create/resume/yield`) are **not available** in PZ's Kahlua VM. Chunked work must use manual state tracking across ticks.
- Fine-grained container-content-change events do not exist — `OnObjectAdded`/`OnObjectAboutToBeRemoved` fire for objects on squares, not for items moving between existing containers.
- Build 42 mod discovery is driven by Java loader code, not root-folder convention: the engine enumerates local mods only when the mod root contains `common/mod.info` or a compatible versioned subfolder such as `42/mod.info` or `42.0/mod.info`. A bare root `mod.info` is not sufficient for discovery.
- Mod load order and file override behavior (`ZomboidFileSystem.activeFileMap`) are real engine concerns, not just Workshop etiquette.
- The best timer available in Lua is `getTimestampMs()` (millisecond resolution). Submillisecond profiling requires Java access via ZombieBuddy.

## Real constraints from Java and Lua boundaries

- Many interesting engine behaviors live in Java, while mod integration often happens in Lua.
- Lua is easier to ship and safer to iterate, but harder to profile deeply and easier to make accidentally expensive.
- Java patching can improve observability and control, but it raises distribution complexity, compatibility surface, and maintenance burden.
- The right question is not whether Java is more powerful. It is whether Lua-only can hit the required performance target with enough observability.

## Source-truth grounding requirement

Every implementation module should be grounded in verified Project Zomboid code references before coding. This project should not invent object names, helper names, or event semantics from memory.

Primary reference set:

- `PZCodebase/Lua/shared/Util/AdjacentFreeTileFinder.lua`
- `PZCodebase/Lua/shared/luautils.lua`
- `PZCodebase/Lua/shared/Items/ItemUtils.lua`
- `PZCodebase/Lua/client/ISUI/ISInventoryPage.lua`
- `PZCodebase/Java/source/zombie/Lua/LuaEventManager.java`
- `PZCodebase/Java/source/zombie/characters/IsoPlayer.java`
- `PZCodebase/Java/source/zombie/gameStates/ChooseGameInfo.java`
- `PZCodebase/Java/source/zombie/ZomboidFileSystem.java`

## Success criteria

- Standing still with the proximity view open does not trigger broad rescans every frame.
- Moving one square triggers one neighborhood epoch transition.
- Walking into a pathologically dense area (200+ corpses, 10K+ items) does not cause a frame spike — budgeted scanning spreads work across multiple ticks while showing stale-but-valid data.
- Dense corpse and dense floor-item scenarios remain bounded by event-driven cache invalidation rather than frame-driven rebuilding.
- The final maintained mod touches fewer high-conflict UI functions than the current Workshop fork.
- The maintained mod can be enabled without ambiguity because it uses its own internal mod id and packaging.
- The planning set includes grounded source references and a test strategy that can validate major logic without launching the game.
- Every module has a single clear responsibility. No logic is duplicated across modules.
