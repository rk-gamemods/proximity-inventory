# Phase 06: Conflict-Minimizing Integration

## Goal

Attach the new proximity system to gameplay and UI flows with the smallest practical hook surface.

## Why this phase matters

The current Workshop fork is risky largely because it patches too much inventory UI behavior. This maintained copy should not repeat that unless profiling and functional gaps force it.

## Core rule

Prefer event listeners and narrow wrappers over broad UI monkey-patches.

## Detailed tasks

1. Inventory the minimum gameplay surfaces the mod must integrate with.
2. Identify which surfaces can be served by data queries instead of UI rewrites.
3. Prefer narrow wrappers around crafting or availability lookups where possible.
4. Add a visible proximity UI only after the data model is stable.
5. Audit every proposed hook against known inventory/storage mods before implementation.

## Integration priorities

### First priority

- Data access needed for nearby availability and transfers.

### Second priority

- Minimal UI surface needed to expose the feature.

### Third priority

- Nice-to-have UI behavior that should be dropped if it forces high-conflict patching.

## Anti-patterns to avoid

- Patching `ISInventoryPage:update` unless absolutely necessary.
- Patching `ISInventoryPane:update` as a default strategy.
- Patching drag and mouse handlers broadly when a narrower action hook exists.
- Making the loot-window arrangement path carry core data logic.

## Grounding references

- `PZCodebase/Lua/client/ISUI/ISInventoryPage.lua` is the central inventory-page surface and confirms how easy it is for broad monkey-patches to collide.
- `PZCodebase/Java/source/zombie/ZomboidFileSystem.java` shows that file override resolution is real engine behavior through `activeFileMap`, which is why minimizing file-level and function-level conflicts matters.

## Conflict posture

- The maintained mod should aim for near-zero conflict by default.
- Core behavior should not depend on replacing broad vanilla UI functions if a narrower query or event hook can satisfy the requirement.
- Simple file conflicts should never be the normal failure mode for this project.

## Required review questions for each hook

- What exact requirement does this hook satisfy?
- Is there a narrower hook that would satisfy it?
- What existing workshop mods are likely to patch the same surface?
- Can the behavior be implemented as a pure query instead of a UI patch?

## Risks

- Broad UI patches will recreate the same conflict profile as the Workshop fork.
- Conflating data and presentation will make future optimization harder.
- Over-integrating with every inventory path will create maintenance drag.

## Exit criteria

- The maintained mod has a documented hook list and rationale.
- No high-conflict hook is accepted without an explicit reason.
- The data model remains usable even if some optional UI polish is deferred.
