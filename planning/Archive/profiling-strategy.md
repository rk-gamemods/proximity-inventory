# Profiling Strategy

## Goal

Adopt a profiling posture closer to ProxiCraft: high-resolution timing, explicit operation reports, low-cost always-on counters, and optional deeper live profiling when we need to prove where the lag really comes from.

## Why this matters

Proximity inventory mods are infamous for hiding catastrophic complexity behind apparently small convenience features. If we do not instrument early and deeply, we will optimize by superstition.

## Reference model

The conceptual reference is ProxiCraft's profiling depth:

- `ProxiCraft/PerformanceProfiler.cs`
- `ProxiCraft/FlightRecorder.cs`
- `ProxiCraft/StartupHealthCheck.cs`

Important ideas to carry over conceptually:
- high-resolution timers rather than coarse timestamps
- per-operation timing rather than only total-frame timing
- optional live profiling mode rather than permanent heavy overhead
- report generation that names the hottest operations directly
- cheap baseline counters that remain available even when detailed profiling is off

## Profiling tiers

### Tier 0: Always-on cheap counters

Purpose:
- safe for development and normal live usage

Examples:
- neighborhood rebuild count
- targeted dirty count
- aggregate build count
- cache hit and miss count
- source counts and item counts per epoch

### Tier 1: Detailed operation timers

Purpose:
- opt-in profiling during tests and live troubleshooting

Examples:
- `BuildActiveNeighborhood`
- `DiscoverSquareSources`
- `BuildAggregateCounts`
- `BuildProxView`
- `ResolveCraftAvailability`
- `ResolveTransferSource`

Metrics per operation:
- call count
- total time
- average time
- max time
- optional percentile timing when enough samples exist

### Tier 2: Snapshot reports

Purpose:
- compare before and after an optimization
- export current bottleneck picture

Report sections:
- global status
- hottest operations by total time
- hottest operations by max spike
- epoch summaries
- worst observed local density
- cache efficiency summary

## Timer strategy

### Off-game test environment
- Use `os.clock()` in standalone Lua — typically microsecond precision on modern systems.
- This is the PRIMARY environment for per-operation profiling because it offers meaningful resolution.
- Wrap each major operation with a profiler helper so reports are consistent.

### Live runtime (PZ Lua)
- Use `getTimestampMs()` — `System.currentTimeMillis()`, millisecond wall-clock only.
- **Limitation:** Operations completing in <1ms will read as 0ms. This includes most cache lookups, single-container queries, and neighborhood rebuilds.
- Detailed per-call timers are useful only for operations that take >1ms (aggregate builds over large sources, dense discovery scans).
- For sub-ms operations, use **batch timing**: run the operation N times, measure total ms, divide. This gives meaningful averages.
- **Submillisecond live profiling requires ZombieBuddy** (`System.nanoTime()` via Java). This is the strongest concrete argument for the ZombieBuddy escalation path.

### Timer summary

| Environment | Function | Resolution | Best for |
|-------------|----------|-----------|----------|
| Off-game Lua | `os.clock()` | ~microsecond | Per-operation profiling, algorithm tuning |
| Live PZ Lua | `getTimestampMs()` | millisecond | Aggregate builds, dense scans, batch timing |
| ZombieBuddy (future) | `System.nanoTime()` | nanosecond | Sub-ms live profiling, spike detection |

## Profiling report requirements

The report should answer these questions directly:

1. Is the lag actually inside our mod?
2. If yes, which function or operation is hottest?
3. Is the cost caused by rebuild frequency, per-build density, or bad steady-state cache reuse?
4. Did the latest optimization improve total time, spike time, or just move the work elsewhere?

## Recommended operation catalog for v1

- `MovementEpochTransition`
- `NeighborhoodMembershipBuild`
- `SquareDiscovery`
- `ScanTickProcessing` (per-tick scanner work within budget)
- `ScanTotalCompletion` (total ticks to complete a full scan)
- `TargetedInvalidation`
- `FallbackInvalidation`
- `AggregateCountBuild`
- `AvailabilityLookup`
- `TransferResolution`
- `ProxViewMaterialization`
- `ProfilingReportBuild`

## Key performance metric: scanner budget compliance

The budgeted scanner (Phase 03) is the core smoothness guarantee. The profiler must specifically track:

- **Per-tick wall-clock time** of the scanner's OnTick handler.
- **Budget overrun count**: any tick where scanner time exceeded `ProxConfig.SCAN_BUDGET_MS`.
- **Ticks to complete**: how many OnTick calls until a scan reaches "ready".
- **Scan cancel count**: how often a new epoch cancels an in-progress scan.

A non-zero budget overrun count is a bug. The profiler report should flag this prominently.

## Reporting posture

- Off-game tests should support profiler reports by default.
- Live runtime should support optional profiler toggles and reports.
- The profiler should be able to compare two runs of the same hostile fixture or gameplay scenario.

## Risks

- Profilers that are too heavy distort the hot path they are trying to measure.
- Profilers that are too vague are useless for optimization.
- Profiling only in live runtime makes regression analysis much slower.

## Exit criteria

- The project can produce a named hot-path report in both off-game tests and optional live runtime.
- The report can rank operations by total time and spike time.
- Optimization work can be validated by comparing profiler snapshots rather than relying on feel.