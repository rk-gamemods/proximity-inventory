# Phase 01: Data Model

## Goal

Define a cache-oriented data model that makes the bounded 9-square neighborhood the center of the system.

## Core design principle

The model should store concrete nearby sources and derived summaries. It should not store a synthetic merged container as the authoritative truth.

## Data layers

### Layer A: Active neighborhood

Purpose:

- Represent the exact current spatial working set.

Suggested fields:

- `epoch`
- `playerSquareKey`
- `activeSquareKeys`
- `reachableSquareKeys`

Properties:

- Maximum of 9 squares.
- Rebuilt only when the player changes square or when a full neighborhood refresh is forced.

### Layer B: Square state

Purpose:

- Store discovered sources on each active square.

Suggested fields per square:

- `squareKey`
- `version`
- `reachable`
- `containers`
- `corpses`
- `worldItems`
- `lastDiscoveryReason`

Properties:

- Source lists are references/identities, not copied item payloads.

### Layer C: Source state

Purpose:

- Track each concrete reachable source.

Suggested fields per source:

- `sourceKey`
- `sourceType`
- `squareKey`
- `reachable`
- `containerRef` or `worldObjectRef`
- `lastKnownItemCount`
- `lastScannedEpoch`
- `dirty`

Properties:

- This is the unit that transfer and query logic should operate against.

### Layer D: Aggregate state

Purpose:

- Store derived summaries for the current neighborhood epoch.

Suggested fields:

- `aggregateEpoch`
- `sourceKeys`
- `aggregateCountsByType`
- `aggregateWeightMaybe`
- `buildReason`
- `builtAtTick`

Properties:

- Built lazily.
- Invalidated when any relevant square or source becomes dirty.

## Identity strategy

The design needs stable keys for:

- squares
- concrete sources
- aggregate epochs

Recommended approach:

- pack `(x, y, z)` into a stable square key string or integer format
- derive source keys from square key plus source identity characteristics
- never key aggregate state directly to UI widgets

## Required invariants

- Every included source belongs to exactly one active square.
- Every aggregate count belongs to exactly one aggregate epoch.
- Rebuilding the prox-view cannot mutate source truth.
- Reachability is stored as data, not recomputed casually in every query path.

## Implementation notes

- Keep the model small enough to log and inspect.
- Prefer explicit invalidation flags over implicit “maybe stale” behavior.
- Design the model so a future ZombieBuddy helper could populate or validate it without changing the public shape.
- Assume pathological local density and avoid storing duplicated item payloads where references plus derived summaries are enough.
- Prefer data structures that make repeated membership and count lookups O(1) average for the current epoch.

## Grounding references

- `PZCodebase/Lua/shared/Items/ItemUtils.lua` confirms the existing player-container enumeration pattern and shows that container lists are built as object references, not copied payloads.
- `PZCodebase/Lua/client/ISUI/ISInventoryPage.lua` confirms that inventory UI rebuilds happen through `ISInventoryPage.dirtyUI`, reinforcing the need to keep our own data model independent of a visible merged container.

## Exit criteria

- Cache layers are defined clearly enough to start coding module boundaries.
- Identity and invalidation rules are explicit.
- The team can explain where each kind of state belongs and where it does not belong.
