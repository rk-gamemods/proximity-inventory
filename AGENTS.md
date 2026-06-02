# ProximityInventoryLocal — Project-Specific Guidance

**Parent guidance:** Always read `../AGENTS.md` (PZMods-level) first. This file adds project-specific rules.

---

## What This Mod Does

Injects a single "Nearby Items" virtual tab into the PZ loot panel showing ALL items from nearby containers/corpses in one unified inventory. Uses chunked delta materialization for performance.

---

## Project Structure

```
ProximityInventoryLocal/
  media/lua/                        ← SOURCE OF TRUTH for all code
    client/ProxInventory/           ← Client-side: ProxInit, ProxIntegration, ProxEvents
    shared/ProxInventory/           ← Shared: ProxState, ProxScanner, ProxConfig, etc.
  test/run_tests.lua                ← Test suite (standard Lua, mocks PZ APIs)
  release/ProximityInventoryLocal/  ← Deployable package (robocopy to Zomboid/mods/)
  planning/                         ← Design docs, goals
  mod.info                          ← Root mod.info
  poster.png                        ← Mod thumbnail
```

---

## Module Architecture

| Module | Location | Role |
|--------|----------|------|
| ProxInit | client | Entry point, event registration, creates handler |
| ProxIntegration | client | Core: "begin"/"buttonsAdded" handler, virtual tab injection, pool decontamination |
| ProxEvents | client | Object-added/removed event hooks |
| ProxState | shared | Scan state machine, source tracking, epoch management |
| ProxScanner | shared | Square discovery, container/corpse scanning |
| ProxDiscovery | shared | Neighborhood building, reachability |
| ProxNeighborhood | shared | Direction-based adjacent square logic |
| ProxAggregate | shared | Item aggregation, hash-based O(1) lookup |
| ProxQuery | shared | Public query API (hasNearbyItem, getUniqueItemTypes) |
| ProxMaterializer | shared | Chunked delta materialization, FPS-adaptive budget |
| ProxConfig | shared | All tunable parameters |
| ProxCounters | shared | Performance counters |
| ProxProfiler | shared | Timer-based profiling at configurable tiers |
| ProxProfilerUI | client | Overlay rendering, hotkey hint display |
| ProxSettingsUI | client | Mod Options registration (keybinds, highlight toggle) |
| ProxHighlight | client | World highlight for nearby source containers |
| ProxKeys | shared | Square/source key generation |

---

## ProxIntegration Design (Click Dispatch Safety)

The integration hooks TWO events:

1. **"begin"**: Removes our cached virtual button from `buttonPool` before PZ consumes it during `addContainerButton` calls. This prevents pool-order contamination (see PZMods AGENTS.md § Button Pool System).

2. **"buttonsAdded"**: Re-inserts cached button into pool front → `addContainerButton` reuses it → pins to position 1 → updates Y positions.

**No panel child reorder** — Java `UIElement.onMouseDown` uses Y-position bounds (not array index) for click dispatch, so correct Y positions are sufficient.

---

## Build & Deploy

```powershell
# 1. Run tests (MUST pass 100%) — see Testing Rules for full-path fallback
cd ProximityInventoryLocal
lua test/run_tests.lua

# 2. Sync source media to release
robocopy "media" "release\ProximityInventoryLocal\42.0\media" /MIR /XD .git

# 3. Sync source metadata to release root + release version folder
Copy-Item "mod.info" "release\ProximityInventoryLocal\mod.info" -Force
Copy-Item "mod.info" "release\ProximityInventoryLocal\42.0\mod.info" -Force
Copy-Item "poster.png" "release\ProximityInventoryLocal\42.0\poster.png" -Force

# 4. Deploy release to live
robocopy "release\ProximityInventoryLocal" "C:\Users\Admin\Zomboid\mods\ProximityInventoryLocal" /MIR

# 5. Verify hashes match
Get-ChildItem -Recurse "release\ProximityInventoryLocal\42.0\media" -File |
  ForEach-Object {
    $live = $_.FullName.Replace("release\ProximityInventoryLocal", "C:\Users\Admin\Zomboid\mods\ProximityInventoryLocal")
    $match = (Get-FileHash $_.FullName).Hash -eq (Get-FileHash $live).Hash
    "$($_.Name): $(if($match){'OK'}else{'STALE'})"
  }
```

Then in PZ: **Exit to Desktop** (NOT main menu) → relaunch.

---

## Release Sync Rules

- **The `release/` folder is the distributable mod.** It is what gets deployed to the game or shared for download.
- **After ANY code change, the release folder MUST be synced.** Never leave the release folder stale.
- Sync command (from `ProximityInventoryLocal/` in bash):

  ```bash
  cp media/lua/client/ProxInventory/*.lua release/ProximityInventoryLocal/42.0/media/lua/client/ProxInventory/
  cp media/lua/shared/ProxInventory/*.lua release/ProximityInventoryLocal/42.0/media/lua/shared/ProxInventory/
  ```

- If `ProxConfig.VERSION` changes, update `modversion` in both `release/ProximityInventoryLocal/mod.info` and `release/ProximityInventoryLocal/42.0/mod.info`.

---

## Testing Rules

- ALL tests must pass before any deploy — no exceptions
- **Test command** (from `ProximityInventoryLocal/`):
  - PowerShell/cmd: `lua test/run_tests.lua` (if `lua` is on PATH)
  - Bash/AI agents: `"C:\Users\Admin\AppData\Local\Programs\Lua\bin\lua.exe" test/run_tests.lua` (full path — `lua` is often not on the bash PATH)
- Lua interpreter: `DEVCOM.Lua` via winget, installed at `C:\Users\Admin\AppData\Local\Programs\Lua\bin\lua.exe`
- Tests mock PZ Java APIs (ItemContainer, IsoGridSquare, ArrayList, etc.)
- Mock `addContainerButton` must simulate button pool behavior (take from pool front, set inventory)
- Mock panels track `addChild`/`removeChild` calls for verification
- Current verified suite: 146 tests across 17 suites, plus benchmark fixtures (including parametric sweeps) at the end of the run

---

## Known Gotchas (Project-Specific)

- **Pool decontamination is mandatory**: Without the "begin" handler removing our button from pool, every click selects the wrong container (+1 offset). See root cause doc.
- **`onBackpackMouseUp` double-fire**: Vanilla PZ fires `onBackpackClick` twice per click. Between fires, `refreshBackpacks()` runs and pool-reuses buttons. Our extra button shifts pool assignments.
- **Inject at `"begin"`, not `"buttonsAdded"`**: adding the virtual button first lets vanilla place real containers below it naturally. Post-build reordering is the wrong shape for this UI.
- **Materializer epoch skip**: Second tick with same epoch is O(1) — no redundant work.
- **Movement gate**: All materializer work skipped while player is moving.
- **FPS-adaptive budget**: Materializer adjusts chunk size based on `getAverageFPS()`.

## Normal-operation blockers

When a tool, MCP server, index, automation, config surface, or other setup piece is required for normal operation, a failure in that surface is repair work, not a note to leave behind. Diagnose and fix the blocker when it is within local control. Use a temporary fallback only to keep work moving while the repair is underway, and record any remaining remount, restart, approval, or external-state requirement explicitly.
