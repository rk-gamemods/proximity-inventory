# Phase 02: Spatial Membership

## Goal

Define exactly which squares belong to the active neighborhood and when that neighborhood changes.

## Core rule

The active neighborhood is the player square plus the 8 immediately adjacent same-Z squares only.

## Why this phase matters

This phase is the broad-phase performance win. If this boundary stays fixed and event-driven, the system avoids turning into an ever-expanding local search problem.

## Required behavior

- Same Z level only.
- Maximum of 9 candidate squares.
- Strict reachability, not raw geometry only.
- Neighborhood rebuild only when the player crosses into a new square or a full refresh is explicitly forced.

## Detailed tasks

1. Define the square-key packing format.
2. Define the direction enumeration for the 8 adjacent squares.
3. Define how to collect candidate squares from the player square.
4. Define the strict reachability check for each candidate.
5. Define what happens when a square is unloaded, nil, or temporarily inaccessible.
6. Define the epoch bump rule when the player changes square.

## Reachability policy

A square is in the working set only if:

- it is the player square, or
- it is one of the 8 adjacent same-Z squares and the edge is considered reachable according to the relevant wall and blocked-edge rules.

Practical meaning:

- An adjacent room behind a closed or blocked barrier should not count just because it is geometrically adjacent.

## State transitions

- Player remains on the same square: no neighborhood rebuild.
- Player crosses into a new square: full neighborhood recompute and new epoch.
- Forced rebuild requested: recompute neighborhood and new epoch even if the player square did not change.

## Risks

- If reachability is too weak, the mod leaks through walls.
- If reachability is recomputed casually in every query path, the cache loses its value.
- If diagonal logic is sloppy, the mod may incorrectly allow blocked corner access.

## Grounding references

- `PZCodebase/Lua/shared/Util/AdjacentFreeTileFinder.lua` defines `isTileOrAdjacent`, `Find`, and wall-aware adjacency checks using `getAdjacentSquare(...)`, `canStand()`, and blocked-edge logic.
- `PZCodebase/Lua/shared/luautils.lua` shows `walkAdj`, `walkAdjTest`, `getCorrectSquareForWall`, and `playerObj:getSquare():canReachTo(square)` usage, which is the practical behavioral baseline for strict local reachability.

## Performance posture

- Spatial membership must stay fixed-size and branch-predictable.
- No sorting should happen in this phase.
- No full-source iteration should happen here beyond the 9-square membership build itself.

## Exit criteria

- The code path for active-square determination is fully specified.
- There is a single authoritative place where neighborhood membership is computed.
- The team can explain exactly why any given adjacent square is included or excluded.
