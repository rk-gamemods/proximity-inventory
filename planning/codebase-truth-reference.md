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

### Container and inventory enumeration
- `PZCodebase/Lua/shared/Items/ItemUtils.lua`
  - `ItemUtils.getContainers(character)`
  - confirms player-inventory container enumeration via `getItemsFromCategory("Container")`

### Inventory UI refresh
- `PZCodebase/Lua/client/ISUI/ISInventoryPage.lua`
  - `ISInventoryPage.dirtyUI`
  - calls `refreshBackpacks()` on player and loot inventory pages

### Engine events relevant to invalidation
- `PZCodebase/Java/source/zombie/Lua/LuaEventManager.java`
  - registers `OnPlayerMove`
  - registers `OnObjectAdded`
  - registers `OnObjectAboutToBeRemoved`
- `PZCodebase/Java/source/zombie/characters/IsoPlayer.java`
  - triggers `OnPlayerMove`
- `PZCodebase/Java/source/zombie/iso/IsoGridSquare.java`
  - triggers `OnObjectAboutToBeRemoved`
- `PZCodebase/Java/source/zombie/network/packets/AddItemToMapPacket.java`
  - triggers `OnObjectAdded`
- `PZCodebase/Java/source/zombie/network/packets/RemoveItemFromSquarePacket.java`
  - triggers `OnObjectAboutToBeRemoved`

### Square object enumeration patterns
- `PZCodebase/Lua/client/DebugUIs/AdminContextMenu.lua`
  - iterates `square:getObjects():get(i-1)`
- multiple Lua debug and UI files use `square:getObjects():size()` and `square:getObjects():get(i-1)` as the normal object enumeration pattern

### Mod loading and override behavior
- `PZCodebase/Java/source/zombie/ZomboidFileSystem.java`
  - `getAllModFolders(...)`
  - `loadMods(...)`
  - `loadMod(...)`
  - `ChooseGameInfo.getAvailableModDetails(...)`
  - `activeFileMap` override logic
  - confirms that file override behavior is real engine behavior and a direct conflict vector

## Planning rule derived from these references

Before implementing any module, document:
- the concrete PZ files and symbols it depends on
- whether those references are Lua-only, Java-only, or mixed
- whether the module is using stable engine behavior or a narrower compatibility-risky hook