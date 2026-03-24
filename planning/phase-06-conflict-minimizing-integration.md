# Phase 06: Conflict-Minimizing Integration

## Goal

Attach the new proximity system to gameplay and UI flows with the smallest practical hook surface.

## Why this phase matters

The Workshop fork patches 4 vanilla functions: `ISInventoryPage:onBackpackRightMouseDown`, `ISInventoryPage:onBackpackMouseDown`, `ISCraftingUI:getContainers`, and `ISInventoryPaneContextMenu.getContainers`. This maintained copy should do better.

## Core rule

Use `OnRefreshInventoryWindowContainers` as the primary integration surface. Do not monkey-patch vanilla functions unless there is no alternative.

**Efficiency-first:** The integration listener runs only when vanilla triggers a refresh (square/direction change), not every frame. The listener reads from the scanner's completed results — it does no discovery or aggregation itself.

**DRY rule:** This phase reads data from `ProxState` (Phase 01) populated by the scanner (Phase 03). It does not reimplement discovery. It calls `addContainerButton` for each source in the completed results.

## The canonical integration point

`ISInventoryPage.refreshBackpacks()` fires `OnRefreshInventoryWindowContainers` at 4 stages:

| Stage | When in refreshBackpacks() | Best use |
|-------|---------------------------|----------|
| `"begin"` | After clearing backpacks, before any discovery | Add synthetic containers here (Workshop fork approach) |
| `"beforeFloor"` | After all world/furniture containers discovered | Inject nearby containers before floor container is added |
| `"buttonsAdded"` | After floor container added, before selection logic | Modify the complete backpacks list |
| `"end"` | After all selection/UI finalized | Read-only, diagnostic hooks |

**Recommended hook point: `"beforeFloor"` or `"buttonsAdded"`.**

At this stage, we can add discovered nearby containers as individual backpack buttons. The crafting system (`ISInventoryPaneContextMenu.getContainers`) reads directly from these backpack lists, so crafting works automatically.

## Integration surface analysis

### What we hook (event listeners — zero conflict)

| Hook | Vanilla function patched | Conflict risk |
|------|-------------------------|---------------|
| `Events.OnRefreshInventoryWindowContainers.Add(callback)` | None — additive event listener | **Zero** |
| `Events.OnObjectAdded.Add(callback)` | None — additive event listener | **Zero** |
| `Events.OnObjectAboutToBeRemoved.Add(callback)` | None — additive event listener | **Zero** |

### What the Workshop fork patches (for comparison)

| Patch | Vanilla function | Conflict risk | Our approach |
|-------|-----------------|---------------|-------------|
| `ISInventoryPage:onBackpackRightMouseDown` | Moderate | Skip — not needed if no synthetic container |
| `ISInventoryPage:onBackpackMouseDown` | Moderate | Skip — not needed if no synthetic container |
| `ISCraftingUI:getContainers` | **High** — other mods patch this too | Skip — not needed with Option B |
| `ISInventoryPaneContextMenu.getContainers` | **High** — crafting pipeline | Skip — not needed with Option B |

**Result: if we use Option B from Phase 04, the maintained mod patches ZERO vanilla functions.**

## Detailed tasks

1. Implement `OnRefreshInventoryWindowContainers` listener.
2. On `"beforeFloor"` or `"buttonsAdded"`: iterate `ProxState.sources` and add each discovered `ItemContainer` (from furniture containers and corpses) as a backpack button in the loot window.
3. Skip world items (floor items are handled by vanilla's floor container, or deferred).
4. Ensure buttons are labeled with container/source name for clarity.
5. Audit each hook against known Workshop inventory/storage mods.
6. Test with common inventory mods (e.g., Expanded Helicopter Events, Brita's, Hydrocraft) for compatibility.

## Backpack button injection

Vanilla adds backpack buttons with:
```lua
local def = invPage:addContainerButton(container, button_texture, tooltip_text)
```

We add nearby containers the same way inside the event listener. When vanilla refreshes (square/direction change), our listener re-evaluates and adds/removes buttons accordingly.

## Anti-patterns to avoid

- Patching `ISInventoryPage:update` — fires every frame, massive conflict surface.
- Patching `ISInventoryPane:update` — same problem.
- Patching `ISCraftingUI:getContainers` or `ISInventoryPaneContextMenu.getContainers` — only needed for synthetic-container deconfliction.
- Patching drag, mouse, or arrange handlers — only needed for synthetic-container special behavior.
- Making the loot-window arrangement path carry core data logic.

## Required review questions for each hook

- What exact requirement does this hook satisfy?
- Is there a narrower hook that would satisfy it?
- What existing Workshop mods are likely to patch the same surface?
- Can the behavior be implemented as a pure event listener instead of a monkey-patch?

## Deliverables

| # | Deliverable | File |
|---|-------------|------|
| 1 | `OnRefreshInventoryWindowContainers` listener | `media/lua/client/ProxInventory/ProxIntegration.lua` |
| 2 | Backpack button injection logic for nearby containers | Part of ProxIntegration |
| 3 | Hook audit document: list of all hooks with rationale | `planning/hook-audit.md` (or section in this file) |
| 4 | Event listener registration in mod init | `media/lua/client/ProxInventory/ProxInit.lua` |

## Tests for this phase

| # | Test | Method | Pass criteria |
|---|------|--------|---------------|
| 1 | Nearby crate appears as loot tab | In-game: stand adjacent to crate | New backpack button visible |
| 2 | Moving away removes the tab | In-game: walk 2+ squares from crate | Button disappears on next refresh |
| 3 | Crafting sees nearby ingredients | In-game: only source of nails is in nearby crate | Recipes requiring nails show as available |
| 4 | No vanilla functions monkey-patched | Static check: grep for `local orig_` or `ISInventoryPage.` reassignment in our Lua | Zero matches |
| 5 | Mod loads alongside Brita's/Hydrocraft | In-game with other mods: open inventory | No errors, vanilla containers still work |
| 6 | Multiple nearby containers each get own tab | In-game: 3 adjacent containers | 3 separate backpack buttons |
| 7 | Corpse container appears as tab | In-game: stand next to corpse | Corpse inventory accessible |
| 8 | Wall blocks container from appearing | In-game: container behind wall | Not visible as backpack button |
| 9 | Event listener does not fire every frame | Profiling: count listener calls while standing still | Zero calls while standing still (only on refresh trigger) |
| 10 | Conflict policy grep passes | Static: check for forbidden hook patterns | No banned patterns found |

## Grounding references

- `PZCodebase/Lua/client/ISUI/ISInventoryPage.lua` — `OnRefreshInventoryWindowContainers` event at lines 1556, 1790, 1797, 1890. `refreshBackpacks()` is triggered on square/direction change, not every frame.
- `PZCodebase/Lua/client/ISUI/ISInventoryPaneContextMenu.lua` — `getContainers(character)` reads from `getPlayerLoot(playerNum).backpacks`. Our injected containers are automatically included.
- `PZCodebase/Java/source/zombie/ZomboidFileSystem.java` — `activeFileMap` override logic. Our mod places Lua files in unique paths (`ProxInventory/`), avoiding file-level conflicts.
- Workshop fork `ProximityInventory.lua` — uses `Events.OnRefreshInventoryWindowContainers.Add(...)` at `"begin"` and `"buttonsAdded"` stages, proving the API works for this use case.
- Workshop fork `ISInventoryPage.lua` — patches `onBackpackRightMouseDown` and `onBackpackMouseDown` for synthetic-container context menus. Not needed with Option B.
- Workshop fork `CraftingFix.lua` — patches `ISCraftingUI:getContainers` and `ISInventoryPaneContextMenu.getContainers`. Not needed with Option B.

## Conflict posture

- The maintained mod aims for **zero monkey-patches** of vanilla functions.
- All integration is through additive event listeners on `OnRefreshInventoryWindowContainers`, `OnObjectAdded`, and `OnObjectAboutToBeRemoved`.
- Core behavior does not depend on replacing broad vanilla UI functions.
- File-level conflicts are impossible because all Lua files live under the `ProxInventory/` namespace, which vanilla does not use.

## Risks

- If `OnRefreshInventoryWindowContainers` is removed or changed in a future PZ version, the integration breaks cleanly (runtime error at the event registration, not silent corruption).
- If too many nearby containers are injected, the loot window UI becomes crowded. May need a "Nearby" group label or collapsible section in a future phase.
- If floor items are important, they require special handling outside the event listener (synthetic floor container or vanilla floor augmentation).

## Exit criteria

- The maintained mod has zero monkey-patches of vanilla functions.
- All integration is through event listeners and additive container injection.
- Crafting works automatically without custom crafting patches.
- The hook surface is documented with explicit rationale for each listener.
