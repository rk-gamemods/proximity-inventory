# Testing Without Running the Game

## Short answer

Yes, we can automate meaningful tests without launching Project Zomboid, but we need to be honest about what those tests can and cannot prove.

This is a Java runtime environment with a large Lua layer on top. That gives us three realistic test tiers before full in-game validation.

## Tier 1: Static and structural tests

These do not require the game.

### What we can test
- file structure and packaging
- mod id and deployment metadata consistency
- duplicate-id safety rules in project docs and staging scripts
- Lua syntax smoke tests if a Lua parser or `luac` is available
- forbidden-hook checks using grep-based policy tests
- source-truth reference coverage for planned modules

### Why this matters
- catches broken packaging and obvious syntax problems early
- enforces the low-conflict posture before runtime

## Tier 2: Pure algorithm tests with mocks

These also do not require the game.

### What we can test
- square-key packing and neighborhood generation
- epoch transitions on movement
- targeted versus full invalidation logic
- aggregate-count building and cache-hit behavior
- deterministic source ordering
- high-density synthetic datasets such as 100,000 items across 100+ mock sources
- per-function and per-operation timing in a controlled environment using high-resolution timers

### How to do it
- keep core logic in pure Lua modules that accept small adapter objects rather than raw game globals everywhere
- build test doubles for player, square, source, and item objects with only the methods the algorithm actually needs: `getX()`, `getY()`, `getZ()`, `getAdjacentSquare(dir)`, `canReachTo(other)`, `getObjects()`, `getWorldObjects()`, `getStaticMovingObjects()`, `getContainerCount()`, `getContainerByIndex(i)`, `getContainer()`, `getItem()`, `getItems()`, `getFullType()`
- use `os.clock()` for microsecond-precision timing in the off-game harness (NOT `getTimestampMs()` which is PZ-runtime-only)
- replay hostile local scenarios as fixtures (see phase-09 fixture catalog)

### What this proves
- the data model and hot-path algorithms are correct and scale sensibly in isolation
- the hot path can be profiled repeatedly without live runtime noise

### What this does not prove
- real engine hook timing
- actual object identity semantics in the live runtime
- UI integration correctness

## Tier 3: Java compile and helper tests

Relevant only if we later add a Java helper layer.

### What we can test
- Java compilation against Project Zomboid classes and ZombieBuddy APIs
- helper-method unit tests for non-runtime logic
- serialization, key packing, or profiling helper correctness

### What this proves
- future Java helper code compiles and basic helper logic behaves correctly

### What this does not prove
- live patch compatibility inside the running game

## Recommended test posture for v1

Because v1 is Lua-first and no-ZombieBuddy:

1. Build the hot-path logic as pure modules wherever possible.
2. Add a small off-game test harness for algorithm and fixture tests.
3. Add policy checks that reject high-conflict hook choices unless explicitly approved.
4. Treat in-game validation as the final integration tier, not the first place logic is tested.
5. Include a profiler mode in the off-game test harness so dense fixtures can emit the same style of operation report we want to use later in live runtime.

## Candidate off-game test suites

### 1. Neighborhood math suite
- current square plus 8 adjacent same-Z squares only
- blocked-edge exclusion behavior
- epoch bump behavior on square transition

### 2. Invalidation suite
- object add on active square causes targeted dirty
- object remove on active square causes targeted dirty
- movement causes full neighborhood epoch change
- standing still does not force full rebuild

### 3. Aggregate-count suite
- one dirty epoch build, many steady-state cache hits
- deterministic counts across hostile local datasets
- worst-case local density fixture timings

### 4. Budgeted scanner suite
- scan state machine transitions: idle → scanning → ready
- per-tick budget compliance: scanner stops within budgetMs
- multi-tick completion: dense square processed across N ticks
- scan cancel on new epoch: partial data discarded, lastCompleteResults preserved
- stale-while-building: queries during scan return previous data
- rapid movement: multiple scan cancels do not corrupt state

### 5. Profiler suite
- high-resolution timers around each major operation
- report sorted by total time, max time, and average time
- optional percentile summaries for repeated fixture runs
- compare profiling snapshots before and after an optimization

### 6. Conflict-policy suite
- grep-based checks for forbidden broad hook surfaces unless explicitly allowed
- packaging checks for unique internal id and deployment paths

## Automation limits

We cannot honestly claim to automate full gameplay micro-simulation without the game runtime.

What we can do instead is:
- micro-simulate the algorithmic world using mocks and fixtures
- stress-test the hot-path logic outside the game
- reserve actual gameplay verification for later in-game integration runs
- use the same profiling vocabulary off-game and in live runtime so optimization work is comparable across environments

That is still useful, because the biggest risk here is algorithmic blow-up under dense local conditions. Off-game fixtures are a good way to catch that early.

## Grounding references

- `PZCodebase/Java/source/zombie/Lua/LuaEventManager.java` confirms the real event names we need to model in tests.
- `PZCodebase/Lua/shared/Util/AdjacentFreeTileFinder.lua` and `PZCodebase/Lua/shared/luautils.lua` ground the reachability and adjacency behavior we should mimic in off-game fixtures.
- `ZombieBuddy/README.md` confirms that a future Java helper path can be compiled and packaged as a Java mod if profiling later justifies it.
- `ProxiCraft/PerformanceProfiler.cs` is the conceptual model for the depth of profiling we want: high-resolution timers, report generation, and explicit hot-path blame.