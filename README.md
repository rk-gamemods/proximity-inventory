# ProximityInventoryLocal

Maintained local Project Zomboid proximity inventory and proximity crafting mod project.

This project exists because proximity-inventory functionality is critical, high-conflict, and performance-sensitive enough that relying on abandoned or lightly fixed Workshop forks is not acceptable.

Current status: planning and architecture only.

Planning documents live in [planning/README.md](planning/README.md).

Current implementation posture:

- Build without ZombieBuddy for now.
- Keep the design ready for a later narrow Java helper layer only if profiling proves it is necessary.
- Optimize for extreme local density rather than average-case mod stacks.
- Ground all implementation modules in verified Project Zomboid source references before coding them.

Initial design direction:

- Single-player first.
- Same-Z player square plus the 8 adjacent squares only.
- Strict reachability across walls and blocked edges.
- Supported nearby sources in v1: world containers, corpse inventories, and loose floor/world items.
- Vehicles, nested nearby containers, and multiplayer are deferred.
- Target design scale: 100,000+ items across 100+ nearby sources should still behave like a bounded local query system, not a frame-driven rescan system.

Reference inputs for this project:

- Archived Workshop fork review and regression notes.
- ProxiCraft architectural lessons from 7D2D.
- Local Project Zomboid codebase and tooling under `PZCodebase` and `PZ-DecompilerScript`.
- ZombieBuddy kept in reserve as a later optimization and observability path, not as the starting implementation.
