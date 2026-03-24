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
- use the highest precision timer the chosen test harness runtime exposes
- wrap each major operation with a profiler helper so reports are consistent across tests

### Live runtime
- use the highest precision timer safely available in the runtime
- detailed profiling should be opt-in to avoid unnecessary overhead
- low-cost counters should remain available even when detailed timing is off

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
- `TargetedInvalidation`
- `FallbackInvalidation`
- `AggregateCountBuild`
- `AvailabilityLookup`
- `TransferResolution`
- `ProxViewMaterialization`
- `ProfilingReportBuild`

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