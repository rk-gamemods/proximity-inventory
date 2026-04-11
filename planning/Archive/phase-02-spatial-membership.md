# Phase 02: Spatial Membership

## Goal

Define exactly which squares belong to the active neighborhood and when that neighborhood changes.

## Core rule

The active neighborhood is the player square plus the 8 immediately adjacent same-Z squares only. Same-Z means same floor level. Stacked containers on the same tile (shelves, crates floor-to-ceiling) are all within the same square.

**Efficiency-first:** This phase computes ONLY spatial membership (max 9 squares). It does not enumerate objects, classify sources, or build aggregates. Those are separate modules (Phase 03, Phase 05).

**DRY rule:** Square key format is defined in Phase 01 (`ProxKeys`). This phase calls that function, not a local copy.

## Why this phase matters

This phase is the broad-phase performance win. If this boundary stays fixed and event-driven, the system avoids turning into an ever-expanding local search problem.

## Critical correction: OnPlayerMove is NOT a square-change signal

`OnPlayerMove` fires **every frame** while the player is moving (gated on `isJustMoved()` in `IsoPlayer.java` line 2202). It is NOT a per-square-transition event.

The correct pattern for detecting square changes is what vanilla `ISInventoryPage:update()` already uses:

```lua
local currentSquare = playerObj:getCurrentSquare()
if currentSquare ~= self.lastSquare then
    -- player changed square: rebuild neighborhood
    self.lastSquare = currentSquare
end
```

This comparison should happen in an `update()` tick or via the `OnRefreshInventoryWindowContainers` event (which vanilla already fires on square/direction changes). Do NOT register a raw `OnPlayerMove` listener for neighborhood rebuild.

## Required behavior

- Same Z level only.
- Maximum of 9 candidate squares.
- Strict reachability via `IsoGridSquare:canReachTo(other)`, not raw geometry only.
- Neighborhood rebuild only when the player crosses into a new square or a full refresh is explicitly forced.

## Detailed tasks

1. Define the square-key packing format (`x_y_z` string).
2. Define the direction enumeration for the 8 adjacent squares using `getAdjacentSquare(dir)` where `dir` is 0-7.
3. Define how to collect candidate squares from the player square — `playerSquare:getAdjacentSquare(dir)` for dir 0..7, filtering `nil` (unloaded chunks/map edges).
4. Define the strict reachability check — `playerSquare:canReachTo(candidateSquare)` for each candidate.
5. Define what happens when a square is `nil` (unloaded, map edge): skip it, do not error.
6. Define the epoch bump rule: compare `playerObj:getCurrentSquare()` to stored reference every tick; bump epoch only when they differ.
7. Define direction-change handling: vanilla `refreshBackpacks()` also fires on direction change. Decide if neighborhood needs rebuild on turn (probably not — reachability doesn't change on facing change).

## canReachTo cost analysis

`IsoGridSquare:canReachTo(other)` (line 822 of `IsoGridSquare.java`) checks:
- Same-square → true (O(1))
- Distance ≤ 1 in x/y, same z (O(1))
- `isWindowBlockedTo(other)` — small object-list scan for `IsoWindow`
- `isDoorBlockedTo(other)` — small object-list scan for blocked doors
- Wall exclusion list checks (sprite property lookups)
- Stair checks (O(1))

Total cost for 8 calls: negligible. **Safe to call every square transition.**

## Reachability policy

A square is in the working set only if:

- it is the player square, or
- it is one of the 8 adjacent same-Z squares AND `playerSquare:canReachTo(candidateSquare)` returns true.

Practical meaning:

- An adjacent room behind a wall or blocked door is excluded.
- A diagonal square blocked by corner walls is excluded.
- An unloaded square (nil from `getAdjacentSquare`) is excluded.

## State transitions

- Player remains on the same square: no neighborhood rebuild. This is the common case.
- Player crosses into a new square: full neighborhood recompute, new epoch, all square states re-evaluated.
- Forced rebuild requested: recompute neighborhood and new epoch even if the player square did not change (escape hatch for edge cases).

## Deliverables

| # | Deliverable | File |
|---|-------------|------|
| 1 | Neighborhood builder function: `buildNeighborhood(playerObj) -> activeSquares` | `media/lua/shared/ProxInventory/ProxNeighborhood.lua` |
| 2 | Square-change detector for tick/update integration | Part of ProxNeighborhood or caller |
| 3 | Direction constant table (0-7 → dx,dy names) | Part of ProxNeighborhood module |
| 4 | Integration with ProxState epoch bump | Calls ProxState.bumpEpoch() |

## Tests for this phase

| # | Test | Method | Pass criteria |
|---|------|--------|---------------|
| 1 | Player square always included | Off-game: mock player at (5,5,0) | activeSquares contains "5_5_0" with reachable=true |
| 2 | 8 adjacent squares enumerated | Off-game: mock open area, all canReachTo=true | 9 total squares (1 player + 8 adjacent) |
| 3 | Blocked wall excludes square | Off-game: mock canReachTo returning false for dir=0 | That square absent from activeSquares |
| 4 | Nil adjacent square handled | Off-game: mock getAdjacentSquare returns nil for dir=3 | 8 total squares, no error |
| 5 | Same-square tick does not rebuild | Off-game: call detector twice with same square | Epoch unchanged, rebuild count stays 0 |
| 6 | Square change bumps epoch | Off-game: change mock player square | Epoch increments by 1, rebuild count increments |
| 7 | Same-Z only | Off-game: mock adjacent square at different Z | Excluded from activeSquares |
| 8 | Deterministic output | Off-game: rebuild same neighborhood 100 times | Identical activeSquares each time |

## Grounding references

- `PZCodebase/Lua/shared/Util/AdjacentFreeTileFinder.lua` — `isTileOrAdjacent`, `Find`, wall-aware adjacency using `getAdjacentSquare(...)`, `canStand()`, and blocked-edge logic.
- `PZCodebase/Lua/shared/luautils.lua` — `walkAdj`, `walkAdjTest`, `getCorrectSquareForWall`, and `playerObj:getSquare():canReachTo(square)`.
- `PZCodebase/Java/source/zombie/iso/IsoGridSquare.java` — `canReachTo(IsoGridSquare other)` at line 822: cheap integer + small-list checks. `getAdjacentSquare(int dir)` for 8-direction adjacency.
- `PZCodebase/Java/source/zombie/characters/IsoPlayer.java` — `OnPlayerMove` fires on `isJustMoved()` which is true **every frame during movement**, not per square change.
- `PZCodebase/Lua/client/ISUI/ISInventoryPage.lua` — vanilla square-change detection: `self.lastSquare ~= playerObj:getCurrentSquare()` in `update()`.

## Performance posture

- Spatial membership must stay fixed-size (max 9 squares) and branch-predictable.
- This phase is cheap enough to run synchronously in one tick (no budgeting needed). 8 `canReachTo()` calls = negligible cost.
- No sorting should happen in this phase.
- No full-source iteration should happen here — only the 9-candidate membership build itself.
- After membership is determined, the result is handed to Phase 03's `ProxScanner` which queues the squares for budgeted discovery.

## Risks

- Using `OnPlayerMove` as the rebuild trigger would fire the rebuild every frame during movement — a catastrophic performance bug.
- If reachability is too weak (geometry-only without `canReachTo`), the mod leaks items through walls.
- If reachability is recomputed casually in query paths instead of cached in neighborhood state, the cache model loses its value.
- If diagonal logic is sloppy, the mod may incorrectly allow blocked corner access (but `canReachTo` handles this correctly in vanilla).

## Exit criteria

- The code path for active-square determination is fully specified with concrete API calls.
- Square-change detection uses stored-reference comparison, NOT `OnPlayerMove`.
- There is a single authoritative place where neighborhood membership is computed.
- The team can explain exactly why any given adjacent square is included or excluded, grounded in `canReachTo` behavior.
