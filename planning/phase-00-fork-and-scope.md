# Phase 00: Fork and Scope

## Goal

Create a clean maintained project identity and lock the problem boundary before any code exists.

## Why this phase matters

The Workshop original and fixed fork already collide on the same internal mod id. If the maintained project starts by inheriting that identity, operational ambiguity is built in from day one.

## Decisions to lock

- New internal mod id for the maintained project.
- New project folder under `GameMods/PZMods`.
- New deployment target under `Zomboid/mods`.
- Single-player only for v1.
- Same-Z current square plus 8 adjacent squares only.
- Included nearby sources: world containers, corpse inventories, loose floor/world items.
- Deferred features: vehicles, nested containers, multiplayer, cross-floor reach.
- Build without ZombieBuddy in v1.
- Require source-truth references for each implementation module before coding starts.

## Deliverables

- Source project folder exists.
- Planning folder exists.
- Project id strategy is documented.
- Workshop archive is treated as reference material only.
- No live same-id activation ambiguity remains in the planned maintained path.

## Detailed tasks

1. Choose the maintained project name and internal id.
2. Record why `ProximityInventory` cannot be reused safely.
3. Create the planning workspace and seed documents.
4. Define v1 scope and explicit non-goals.
5. Define the escalation path for deferred features.
6. Define success metrics that future phases must satisfy.
7. Record the initial no-ZombieBuddy posture and the conditions that would justify changing it.
8. Record the source files that establish mod loading and file override behavior.

## Grounding references

- `PZCodebase/Java/source/zombie/ZomboidFileSystem.java` shows mod discovery, loading, and file override behavior through `getAllModFolders(...)`, `loadMods(...)`, `loadMod(...)`, and `activeFileMap`.
- `PZCodebase/Java/source/zombie/ZomboidFileSystem.java` also confirms that duplicate files override earlier ones while `mod.info` and `poster.png` are handled specially.

## Risks

- Reusing the old id would make testing and support ambiguous.
- Leaving scope fuzzy would pull vehicles and multiplayer into the first implementation by drift.
- Failing to define non-goals would encourage premature engine-level work.

## Exit criteria

- The maintained project has a distinct identity.
- Scope is explicit enough that later phases can reject feature creep.
- A future contributor can tell what the project is not trying to solve yet.
