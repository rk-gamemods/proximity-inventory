# ProximityInventoryLocal

Maintained local Project Zomboid proximity inventory and proximity crafting mod project.

This project exists because proximity-inventory functionality is critical, high-conflict, and performance-sensitive enough that relying on abandoned or lightly fixed Workshop forks is not acceptable.

Current status: implemented local maintained mod with automated tests and a release package.

For usage instructions (hotkeys, profiling, settings), see [USERGUIDE.md](USERGUIDE.md).

## Testing

This project has a real off-game test suite. It does not run inside Project Zomboid and it does not require the game to be open.

Verified command:

```powershell
lua test/run_tests.lua
```

Verified result on this machine as of 2026-03-25:

- 146 tests passed
- 0 tests failed
- benchmark fixture run completed at the end of the suite (includes parametric sweeps)

### Required interpreter

The suite runs with standard Lua on Windows. The working package on this machine is:

```powershell
winget install -e --id DEVCOM.Lua --accept-source-agreements --accept-package-agreements
```

Installed binary location:

```text
C:\Users\Admin\AppData\Local\Programs\Lua\bin\lua.exe
```

If `lua` is installed but PowerShell says it is not recognized, repair the user PATH with:

```powershell
$luaBin = 'C:\Users\Admin\AppData\Local\Programs\Lua\bin'
$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
if (-not (($userPath -split ';') | Where-Object { $_.TrimEnd('\\') -ieq $luaBin.TrimEnd('\\') })) {
    [Environment]::SetEnvironmentVariable('Path', ($userPath.TrimEnd(';') + ';' + $luaBin).Trim(';'), 'User')
}
$env:Path = (($env:Path -split ';') + $luaBin | Select-Object -Unique) -join ';'
```

Interpreter verification:

```powershell
Get-Command lua
```

Important constraint: write gameplay code against the Project Zomboid Kahlua subset, but run the off-game tests with standard Lua. The suite is written to stay compatible with the Lua 5.1-style subset used by the game.

## Release Packaging

The `release/ProximityInventoryLocal/` folder contains the distribution-ready mod. This is what gets deployed to the game or shared for download. The dev environment (`media/lua/`) is the source of truth; the release folder must be synced after any code changes.

To update the release after making changes:

```bash
cp media/lua/client/ProxInventory/*.lua release/ProximityInventoryLocal/42.0/media/lua/client/ProxInventory/
cp media/lua/shared/ProxInventory/*.lua release/ProximityInventoryLocal/42.0/media/lua/shared/ProxInventory/
```

Also update `modversion` in both `release/ProximityInventoryLocal/mod.info` and `release/ProximityInventoryLocal/42.0/mod.info` to match `ProxConfig.VERSION`.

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
