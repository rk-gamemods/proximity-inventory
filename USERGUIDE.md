# Proximity Inventory Local - User Guide

## What This Mod Does

Proximity Inventory adds a **Nearby** tab to your inventory panel that shows items from all containers, corpses, and loose items on your tile and the 8 surrounding tiles. You can transfer items from any nearby source without manually opening each container.

Nearby source containers are highlighted in the world when the Nearby tab is selected.

## Basic Usage

1. **Install the mod** and enable it in the Project Zomboid mod manager.
2. **Start a single-player game.** The mod activates automatically.
3. **Open your inventory.** A **Nearby** tab appears alongside your normal inventory tabs.
4. **Click the Nearby tab** to see all items from containers, corpses, and loose items within reach.
5. **Transfer items** by right-clicking or dragging, the same as any vanilla container.

The mod scans your surroundings in the background using a time-budgeted system, so it does not cause frame drops even in areas with many containers.

## Settings

Open **Mods > Options > Proximity Inventory Local** from the main menu to configure:

| Setting | What it does |
|---------|-------------|
| **Toggle profiler** (keybind) | Sets the hotkey for toggling the profiling system on/off. Default: **F9** |
| **Export report** (keybind) | Sets the hotkey for saving a profiling report to a file. Default: **F7** |
| **Highlight nearby sources** (checkbox) | When the Nearby tab is selected, highlights contributing containers in the world using the same yellow outline as vanilla. Default: on |
| **Reset profiling stats** (button) | Clears all accumulated profiling data for a fresh measurement |

## Profiling System

The profiler lets you diagnose performance issues in real time without leaving the game.

### Quick Start

1. **Feel lag or want to investigate performance?** Press **F9**.
2. The profiler overlay appears in the top-left corner of the screen. Timer collection starts immediately.
3. Play normally for a few seconds to accumulate data.
4. **Press F7** to export a detailed report file.
5. **Press F9** again to turn off the profiler (stops all data collection and hides the overlay).

### Overlay

When the profiler is active, the overlay shows:

```
Proximity Profiler
epoch 5 | scan ready | squares 9 | sources 23
items 847 | materialized 847 | refresh 12
budget 3.00ms | settle 3/1
adaptive +0 / -3 | worst budget 3.00ms
mat idle | budget 2.00ms | items 847 | skips e=4 m=2 | pauses 0
timers:
  MaterializerTick avg=1.23 recent=0.98 max=2.10 n=12
  Discovery:Containers avg=0.45 recent=0.30 max=1.20 n=5
[F9] close profiler | [F7] export report
```

**Reading the overlay:**

| Line | Meaning |
|------|---------|
| **epoch / scan / squares / sources** | Current scan cycle number, scan status (idle/scanning/ready), number of active squares, number of discovered sources |
| **items / materialized / refresh** | Total items across all sources, items placed in the virtual container, number of UI refresh calls |
| **budget / settle** | Time budget per scan tick (ms), settle completions vs resets (how often the player stood still long enough to trigger a scan) |
| **adaptive** | Budget bumps (+) when scans were cancelled due to movement, budget decays (-) when scans completed successfully |
| **mat** | Materializer state: phase (idle/diffing/clearing/appending), its budget, item count, epoch/movement skips, budget pauses |
| **timers** | Top 5 hotspots by total time. avg = lifetime average, recent = rolling average of last 32 samples, max = worst single call |

### Exporting a Report

Press **F7** (default) while the profiler is active to write a detailed report file.

The file is saved to your **Zomboid user folder**:
- Windows: `C:\Users\<YourName>\Zomboid\ProxInventory_Report_<timestamp>.txt`

The report includes everything in the overlay plus:
- All counters (not just the top ones)
- Full scanner state (scan epoch, ticks elapsed, budget)
- Aggregate breakdown (total items, sources, build duration)
- Sources grouped by category (furniture, corpse, worldItem) with item counts and percentages
- Top 5 largest sources by item count
- All timer stats (total, avg, recent avg, max, last, call count)

This file can be shared for analysis or compared across sessions.

### Profiling Workflow Examples

**"The game lags when I enter a building"**
1. Stand outside the building, press F9 to start profiling.
2. Walk into the building.
3. Wait a few seconds for scans to complete.
4. Press F7 to export the report.
5. Press F9 to stop profiling.
6. Check the report file — look at the timer breakdown and source category counts.

**"I want to compare two areas"**
1. Go to area A, press F9, wait for a scan cycle, press F7.
2. Go to area B, wait for a scan cycle, press F7.
3. Press F9 to stop.
4. Compare the two report files — timestamps in filenames tell them apart.

**"I want a clean measurement"**
1. Press F9 to start profiling.
2. Open Mods > Options > Proximity Inventory Local and click **Reset profiling stats**.
3. Play through the scenario you want to measure.
4. Press F7 to export.

## Hotkey Reference

| Default Key | Action | Rebindable in |
|-------------|--------|---------------|
| **F9** | Toggle profiler on/off (collection + overlay) | Mods > Options |
| **F7** | Export profiling report to file | Mods > Options |

Both hotkeys can be rebound in **Mods > Options > Proximity Inventory Local**.

## Troubleshooting

**The Nearby tab doesn't appear**
- The mod only works in single-player. Multiplayer is not supported in v1.
- Check `console.txt` for `[ProxInventory]` messages — the mod prints a health check on startup.

**The overlay shows "waiting for init"**
- The mod hasn't finished initializing yet. Wait for the game to fully load.

**Export says "Profiler is OFF"**
- Press F9 first to enable profiling, then F7 to export.

**I can't find the report file**
- Reports are saved to your Zomboid user folder, typically `C:\Users\<YourName>\Zomboid\` on Windows. Look for files named `ProxInventory_Report_*.txt`.
