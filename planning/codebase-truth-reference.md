# Codebase Truth Reference

This file exists to keep implementation planning grounded in verified Project Zomboid code rather than remembered names or guessed APIs.

## Runtime shape

- Project Zomboid in this workspace is a mixed Java and Lua codebase under `PZCodebase/Java/source` and `PZCodebase/Lua`.
- ZombieBuddy is a separate Java agent framework available in the workspace, but the current project posture is to build without it first.

## Verified source references

### Spatial reach and adjacency
- `PZCodebase/Lua/shared/Util/AdjacentFreeTileFinder.lua`
  - `privTrySquareForWalls`
  - `isTileOrAdjacent`
  - `Find`
  - uses `getAdjacentSquare(...)`, `canStand()`, and wall/door blocked-edge logic
- `PZCodebase/Lua/shared/luautils.lua`
  - `walkAdj`
  - `walkAdjTest`
  - `getCorrectSquareForWall`
  - uses `playerObj:getSquare():canReachTo(square)`

### canReachTo implementation (critical for reachability)
- `PZCodebase/Java/source/zombie/iso/IsoGridSquare.java` line 822
  - `canReachTo(IsoGridSquare other)` — checks: same-square shortcut, distance ≤ 1 in x/y, same-Z, `isWindowBlockedTo`, `isDoorBlockedTo`, wall exclusion lists, stair checks, `isWallTo`
  - **Cost: cheap.** Integer arithmetic + small object-list scans. No pathfinding. Safe for 8 calls per square transition.

### Square object enumeration (three distinct APIs)
- `PZCodebase/Java/source/zombie/iso/IsoGridSquare.java`
  - `getObjects()` → `PZArrayList<IsoObject>` — ALL objects including walls, floors, furniture. This is a **flat list**: stacked containers on the same tile (shelves, crates piled 2-3 high) all appear in this single list. Vertical stacking within one Z-level is not a separate spatial concern.
  - `getWorldObjects()` → `ArrayList<IsoWorldInventoryObject>` — dropped floor items only
  - `getStaticMovingObjects()` → `ArrayList<IsoMovingObject>` — corpses, NPCs on this square
  - `getMovingObjects()` → `ArrayList<IsoMovingObject>` — all moving objects including traversing characters
  - `getContainerItem(String type)` → `IsoObject` — first object whose container matches type
  - `getVehicleContainer()` — vehicle on square (out of scope for v1)
  - **Note:** Each `IsoGridSquare` is a single `(x, y, z)` position — one per tile per floor level. Different Z-levels are different squares. Same-Z = same floor.

### Container type hierarchy
- `IsoObject` — base class. Has `getContainer()`, `getContainerCount()`, `getContainerByIndex(i)`
  - `getContainer()` and `getItemContainer()` are identical (both return `this.container`)
  - Multi-container objects (double-door fridge): `getContainerCount() > 1`, iterate with `getContainerByIndex(0..n)`
- `IsoWorldInventoryObject extends IsoObject` — dropped floor item. `getItem()` → `InventoryItem`. NOT a container.
- `IsoMovingObject extends IsoObject` → `IsoDeadBody` — corpse. `getContainer()` returns dead character's inventory.
- `IsoGameCharacter extends IsoMovingObject` → `IsoPlayer` — `getInventory()` for player inventory.

### Container and inventory enumeration
- `PZCodebase/Lua/shared/Items/ItemUtils.lua`
  - `ItemUtils.getContainers(character)`
  - confirms player-inventory container enumeration via `getItemsFromCategory("Container")`

### Inventory UI refresh and extension
- `PZCodebase/Lua/client/ISUI/ISInventoryPage.lua`
  - `ISInventoryPage.dirtyUI` — calls `refreshBackpacks()` on player and loot inventory pages
  - `refreshBackpacks()` — the vanilla discovery routine; fires on square/direction change
  - `OnRefreshInventoryWindowContainers` event — fires at 4 stages:
    - `"begin"` (line 1556) — after clearing backpacks, before any discovery
    - `"beforeFloor"` (line 1790) — after containers/corpses discovered, before floor
    - `"buttonsAdded"` (line 1797) — complete backpack list with floor
    - `"end"` (line 1890) — final state
  - Vanilla square-change detection: `self.lastSquare ~= playerObj:getCurrentSquare()` in `update()`
- `PZCodebase/Lua/client/ISUI/ISInventoryPane.lua`
  - The actual item list rendering pane inside the page

### Crafting system integration
- `PZCodebase/Lua/client/ISUI/ISInventoryPaneContextMenu.lua`
  - `getContainers(character)` — builds crafting container list from `getPlayerInventory(playerNum).backpacks` + `getPlayerLoot(playerNum).backpacks`
  - **Whatever appears as a backpack button is automatically available for crafting**
- `PZCodebase/Java/source/zombie/inventory/RecipeManager.java`
  - `IsRecipeValid(recipe, chr, item, containers)` — takes `ArrayList<ItemContainer>`, iterates all items
- `PZCodebase/Lua/client/Entity/ISUI/Components/Crafting/ISCraftLogicPanel.lua`
  - New entity-based crafting also calls `ISInventoryPaneContextMenu.getContainers(self.player)` — same source

### Engine events relevant to invalidation
- `PZCodebase/Java/source/zombie/Lua/LuaEventManager.java`
  - registers `OnPlayerMove`, `OnObjectAdded`, `OnObjectAboutToBeRemoved`, `OnRefreshInventoryWindowContainers`
- `PZCodebase/Java/source/zombie/characters/IsoPlayer.java` line 2202
  - `triggerEvent("OnPlayerMove", this)` — fires every frame `isJustMoved()` is true
  - **WARNING: fires every frame while moving, NOT per square change**
- `PZCodebase/Java/source/zombie/iso/IsoGridSquare.java` line 6006
  - `triggerEvent("OnObjectAboutToBeRemoved", obj)` — parameter is IsoObject, not square
- `PZCodebase/Java/source/zombie/network/packets/AddItemToMapPacket.java` line 102
  - `triggerEvent("OnObjectAdded", this.obj)` — parameter is IsoObject, not square

### Timer functions available to Lua
- `PZCodebase/Java/source/zombie/Lua/LuaManager.java` lines ~7705-7724
  - `getTimestampMs()` → `System.currentTimeMillis()` — millisecond wall-clock (best available)
  - `getTimestamp()` → `System.currentTimeMillis() / 1000L` — seconds
  - `getTimeInMillis()` → identical to `getTimestampMs()`
  - `getGametimeTimestamp()` → in-game time seconds
  - **No microsecond or nanosecond timer exposed to Lua**

### Events.OnTick and frame-budgeted work (critical for chunked scanning)
- `PZCodebase/Java/source/zombie/gameStates/IngameState.java` lines 1587-1589
  - `LuaEventManager.triggerEvent("OnTick", BoxedStaticValues.toDouble(this.numberTicks))` — fires **once per rendered frame** while unpaused
  - `numberTicks` is a monotonically increasing tick counter, passed as argument
  - **OnTick is the correct hook for spreading work across frames**
- `OnTickEvenPaused` (line 1280) — fires even when paused. Use if processing is needed during pause.
- `Events.OnTick` handler receives one argument: the current tick number (double)
- `getTimestampMs()` is callable inside OnTick handlers — standard pattern for time-budget loops

### Lua coroutine availability
- PZ uses **Kahlua** (`se.krka.kahlua`) as its Lua VM
- Kahlua's internal `Coroutine` class is used for debugger inspection only (`getCurrentCoroutine()`, `getCoroutineTop()`, etc in `LuaManager.java`)
- The standard `CoroutineLib` is **NOT registered** in the environment setup
- `coroutine.create`, `coroutine.resume`, `coroutine.yield` are **not available** to mods
- **All chunked work must use manual state tracking (index counters, pending tables) across OnTick calls**

### Vanilla chunked-work pattern: ISSearchManager (reference implementation)
- `PZCodebase/Lua/client/Foraging/ISSearchManager.lua` lines 46-52, 1191-1201
  - Uses **tick-modulo scheduling**: different methods run at different tick intervals
  ```lua
  ISSearchManager.updateEvents = {
      { method = "updateCurrentZone",      tick = 10 },
      { method = "checkActiveZones",       tick = 30 },
      { method = "checkSquares",           tick = 5 },
      -- etc
  }
  ```
  - Dispatcher in `doUpdateEvents()`: `if self.updateTick % event.tick == 0 then self[event.method](self) end`
  - This IS the PZ-idiomatic pattern for spreading expensive operations across multiple frames
  - Our approach extends this to **time-budget loops** within a single OnTick (process until ms budget exhausted, resume next tick)

### Mod loading and override behavior
- `PZCodebase/Java/source/zombie/ZomboidFileSystem.java`
  - `getAllModFolders(...)`, `loadMods(...)`, `loadMod(...)`, `ChooseGameInfo.getAvailableModDetails(...)`
  - `activeFileMap` override logic — duplicate files override earlier ones
  - `mod.info` and `poster.png` handled specially

### Workshop fork analysis (known monkey-patches)
- `ArchivedMods/3669550831_ProximityInventory_B42_15_Fixed/`
  - `ProximityInventory.lua` — uses `OnRefreshInventoryWindowContainers` at `"begin"` and `"buttonsAdded"`. Creates synthetic `ItemContainer("proxInv")` and copies all items via `getItems():addAll()`.
  - `ISInventoryPage.lua` — patches `onBackpackRightMouseDown` and `onBackpackMouseDown`
  - `CraftingFix.lua` — patches `ISCraftingUI:getContainers` and `ISInventoryPaneContextMenu.getContainers` to remove synthetic container. **Not needed if using individual-container approach (Option B).**

## Planning rules derived from these references

Before implementing any module, document:
- the concrete PZ files and symbols it depends on
- whether those references are Lua-only, Java-only, or mixed
- whether the module is using stable engine behavior or a narrower compatibility-risky hook

Additional critical rules:
- Do NOT use `OnPlayerMove` as a square-change trigger. Use stored-reference comparison.
- Do NOT use `getObjects()` alone for source discovery. Use typed APIs: `getWorldObjects()`, `getStaticMovingObjects()`, then filter `getObjects()` for `getContainerCount() > 0`.
- Do NOT create a synthetic merged container. Use `OnRefreshInventoryWindowContainers` to inject individual containers as backpack buttons.
- Do NOT monkey-patch `ISInventoryPaneContextMenu.getContainers` or `ISCraftingUI:getContainers`. Crafting integration is automatic via backpack button injection.
- Do NOT do unbounded work in a single frame. All discovery and aggregation MUST be time-budgeted via `Events.OnTick` with a configurable ms budget. Show stale data while scanning completes.
- Do NOT define the same data structure in multiple modules. Phase 01 defines all shapes. Other modules reference them.