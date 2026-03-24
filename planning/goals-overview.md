# Goals Overview

## Product goal

Build a first-party maintained proximity inventory and proximity crafting mod for Project Zomboid that preserves the convenience of ProxiCraft-style nearby access without inheriting the scaling problems and hook-conflict surface common in Workshop proximity mods.

## User-facing goals

- Nearby access should feel instant while the player is standing still.
- Nearby access should be spatially strict and predictable.
- The mod should only use the player square plus the 8 immediately adjacent same-Z squares.
- Nearby access should respect blocked edges, walls, and other reachability limits.
- Nearby sources in v1 should include world containers, corpse inventories, and loose floor/world items.
- The maintained copy should be independent of unstable Workshop ownership and duplicate-id ambiguity.

## Technical goals

- Broad-phase spatial work should be effectively O(1) because the working set is capped at 9 squares.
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
- Inventory/UI code is heavily modded by the Workshop ecosystem, so invasive monkey-patching creates conflict chains quickly.
- The engine exposes some useful reachability helpers, but not a clean high-level proximity-inventory API.
- Fine-grained container change events appear limited, so invalidation design must tolerate imperfect signals.
- Mod load order and file override behavior are real engine concerns, not just Workshop etiquette.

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
- `PZCodebase/Java/source/zombie/ZomboidFileSystem.java`

## Success criteria

- Standing still with the proximity view open does not trigger broad rescans every frame.
- Moving one square triggers one neighborhood epoch transition.
- Dense corpse and dense floor-item scenarios remain bounded by event-driven cache invalidation rather than frame-driven rebuilding.
- The final maintained mod touches fewer high-conflict UI functions than the current Workshop fork.
- The maintained mod can be enabled without ambiguity because it uses its own internal mod id and packaging.
- The planning set includes grounded source references and a test strategy that can validate major logic without launching the game.
