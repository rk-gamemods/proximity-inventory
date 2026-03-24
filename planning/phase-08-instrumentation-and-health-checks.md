# Phase 08: Instrumentation and Health Checks

## Goal

Make the system measurable enough to tune and debug without guessing.

## Core principle

If the mod cannot explain its own inclusion decisions, cache behavior, and rebuild costs, it is not ready for performance claims.

## Detailed tasks

1. Define startup health output.
2. Define runtime counters for neighborhood rebuilds, square discovery, aggregate builds, and cache hits.
3. Define debug dumps for current active squares and included sources.
4. Define timing capture for expensive paths.
5. Define a lightweight diagnostic command or toggle.
6. Decide what logs are always-on versus debug-only.
7. Define a profiling report format that can identify bottlenecks at the function or operation level.
8. Define how profiling works both in off-game tests and optional live runtime sessions.

## Startup health checks should report

- mod enabled or disabled state
- multiplayer safety status
- configured source classes
- configured neighborhood policy
- hook points successfully attached
- optional ZombieBuddy helper presence if ever added later

## Runtime metrics to capture

- player square changes
- full neighborhood rebuilds
- targeted square rebuilds
- fallback dirties
- aggregate count builds
- aggregate cache hits and misses
- prox-view builds
- worst local source count observed
- worst local item count observed
- worst measured build duration
- largest observed aggregate map size
- largest observed items-per-source distribution bucket
- time spent in discovery versus aggregation versus prox-view build
- call count, total time, average time, max time, and percentile timing for each profiled operation
- epoch-level timing summaries so one bad rebuild can be correlated to local source counts and item counts

## Diagnostic views worth having

- current epoch
- current player square key
- active square keys
- included source list by square
- excluded source list with reason if practical
- current aggregate count size
- profiler status and current overhead mode
- top N hottest functions or operations by total time and max time
- last profiling report snapshot for export or later comparison

## Risks

- Too little instrumentation will make the team optimize blind.
- Too much always-on logging will become its own performance problem.
- Missing reason codes will make strict reachability bugs hard to diagnose.

## Grounding references

- `PZCodebase/Lua/client/ISUI/ISInventoryPage.lua` shows that UI rebuilds are real and expensive enough to justify explicit instrumentation around our own rebuild triggers.
- `ZombieBuddy/README.md` documents richer runtime introspection options, which we are explicitly deferring until Lua-first instrumentation proves insufficient.
- `ProxiCraft/PerformanceProfiler.cs` demonstrates a deeper profiling posture using high-resolution timers, frame tracking, spike detection, per-operation timing, and explicit reports.
- `ProxiCraft/FlightRecorder.cs` demonstrates always-available diagnostic breadcrumbs for failures and hard-to-reproduce runtime sequences.
- `ProxiCraft/StartupHealthCheck.cs` shows timed startup validation that can be mirrored conceptually for module health and profiling readiness.

## Instrumentation posture

- Logging should be designed to support top-end optimization, not just bug triage.
- Counters and timings must be cheap enough to keep enabled in development during dense local tests.
- High precision timers should be used where available for both off-game tests and optional live runtime profiling.
- Profiling should be tiered: always-on cheap counters, opt-in detailed timers, and opt-in full reports.
- The profiling layer should answer the same question ProxiCraft answers: is the lag ours, and if so, exactly which function or operation is responsible?

## Exit criteria

- The mod can produce a believable explanation of its own behavior.
- The team can measure standing-still behavior versus movement-triggered behavior.
- Performance claims can be tied to actual counters and timings.
- A profiling report can identify the hottest operations without launching into guesswork or manual log archaeology.
