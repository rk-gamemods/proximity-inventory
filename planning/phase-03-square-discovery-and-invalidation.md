# Phase 03: Square Discovery and Invalidation

## Goal

Enumerate nearby source objects once per relevant change and invalidate only the affected local state.

## Core design principle

Discover sources by square. Invalidate by square. Do not rebuild the whole proximity model because one local object changed unless the player neighborhood itself changed.

## Nearby source classes in scope

- World containers
- Corpse inventories
- Loose floor/world items

## Detailed tasks

1. Define the discovery routine for one square.
2. Define how discovery classifies objects into source classes.
3. Define how square discovery writes into `squareState` and `sourceState`.
4. Define targeted invalidation for object add/remove on active squares.
5. Define fallback invalidation when finer-grained signals are missing.
6. Define full-neighborhood invalidation on player square change.

## Discovery policy

For each active square:

- enumerate square objects once
- classify source candidates
- record only concrete references and minimal metadata
- avoid flattening all item payloads during discovery

## Invalidation policy

### Full invalidation

Use when:

- player square changes
- a forced full refresh is triggered

### Targeted invalidation

Use when:

- an object is added on an active square
- an object is about to be removed from an active square
- a source on an active square is known to have changed materially

### Fallback invalidation

Use when:

- the mod detects a UI or inventory change but cannot map it cleanly to one source

Fallback should dirty only the current active neighborhood, not unrelated world state.

## Required counters

- full neighborhood rebuild count
- targeted square rebuild count
- fallback dirty count
- discovery count per square

## Grounding references

- `PZCodebase/Java/source/zombie/Lua/LuaEventManager.java` registers `OnObjectAdded`, `OnObjectAboutToBeRemoved`, and `OnPlayerMove` as real engine event names.
- `PZCodebase/Java/source/zombie/characters/IsoPlayer.java` triggers `OnPlayerMove`.
- `PZCodebase/Java/source/zombie/iso/IsoGridSquare.java` and `PZCodebase/Java/source/zombie/network/packets/RemoveItemFromSquarePacket.java` show `OnObjectAboutToBeRemoved` being triggered during square/object removal flows.
- `PZCodebase/Java/source/zombie/network/packets/AddItemToMapPacket.java` and Lua timed action code such as `ISDropWorldItemAction.lua` show `OnObjectAdded` being used for world-object creation.
- `PZCodebase/Lua/client/DebugUIs/AdminContextMenu.lua` and other Lua files iterate square contents via `square:getObjects():size()` and `square:getObjects():get(i-1)`.

## Performance posture

- Discovery should classify and reference local sources, not duplicate them.
- Targeted invalidation should be the common case. Fallback invalidation is a tolerated escape hatch, not a primary design path.

## Risks

- Overusing fallback invalidation will silently turn the design back into near-full rescans.
- Failing to classify corpse inventories separately will hide a major scaling source.
- Discovery that copies item lists instead of references will create avoidable memory churn.

## Exit criteria

- Square discovery logic is defined clearly enough to implement as a separate module.
- Invalidation reasons are explicit and countable.
- A reviewer can tell which events cause full rebuilds versus targeted dirties.
