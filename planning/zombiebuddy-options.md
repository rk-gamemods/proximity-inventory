# ZombieBuddy Options Assessment

## Question

Does ZombieBuddy give the project meaningfully better options for performance, control, observability, profiling, or engine support than a Lua-only implementation?

## Short answer

Yes, potentially. But not now.

The best current strategy is:

- Build the bounded 9-square design in Lua first.
- Add instrumentation early.
- Profile real dense scenarios.
- Escalate to ZombieBuddy only if measured evidence shows Lua-level hooks are the bottleneck, the observability gap is blocking safe optimization, or a narrow Java helper would remove a proven hot path.

## What ZombieBuddy could improve

### Performance and control

- Patch Java-side container enumeration or inventory query paths directly instead of compensating entirely in Lua.
- Add targeted helper methods that expose nearby source sets or reachability decisions in a cheaper form than repeated Lua object walking.
- Reduce repeated Lua-to-Java traversal overhead in dense local neighborhoods.

### Observability

- Add counters or trace hooks closer to the real engine code.
- Measure how often target Java methods are called during crafting, inventory refresh, and transfer flows.
- Capture deeper timings than a Lua-only stopwatch approach can provide.

### Profiling

- Instrument hot Java methods involved in inventory lookups, container access, corpse access, or UI refresh.
- Compare Lua-side cache costs versus engine-side query costs before over-optimizing the wrong layer.

### Engine support improvements

- Add explicit helper methods or patch points that make proximity queries easier to implement cleanly from Lua.
- Potentially expose a cleaner event for container dirtiness or inventory neighborhood refresh if the existing event surface is too weak.

## What ZombieBuddy costs

- More build and packaging complexity.
- Higher maintenance burden across Project Zomboid versions.
- Larger compatibility surface because Java patches are closer to engine internals.
- Harder debugging when failures happen at the Lua/Java boundary.
- More operational friction for users if the maintained mod eventually ships with Java components.

## Decision framework

Use ZombieBuddy if one or more of these become true:

- Lua-level instrumentation shows neighborhood rebuilds are already bounded, but Java/UI lookup paths remain the dominant cost.
- Lua lacks a safe, narrow hook surface for the required functionality.
- The project needs better profiling than Lua logs can realistically provide.
- A very small Java helper can collapse a large amount of fragile Lua glue.

Stay Lua-only if these are true:

- The 9-square bounded cache model meets performance targets in real dense tests.
- Required hook points exist in Lua without broad invasive monkey-patching.
- Observability from Lua counters and logging is sufficient to explain behavior.

## Recommended architecture posture

### Option A: Lua-only core

Use Lua for the full v1 implementation.

Pros:

- Lowest packaging complexity.
- Fastest iteration loop.
- Easiest to ship as a standard mod.

Cons:

- Less profiling depth.
- More pressure on careful invalidation design.
- Greater temptation to patch UI code broadly if engine-facing helpers are missing.

### Option B: Lua core with optional ZombieBuddy helper layer

Ship the main model in Lua, but reserve a narrow Java helper path for profiling and engine-facing helper methods.

Pros:

- Preserves the simple mod architecture for most logic.
- Gives a measured escalation path.
- Reduces the chance of a premature full-Java rewrite.

Cons:

- Two-layer architecture to maintain.
- Requires discipline to keep the Java side minimal.

### Option C: Java-first rewrite using ZombieBuddy

Push the core proximity model down into Java and expose a thinner Lua/UI shell.

Pros:

- Maximum control.
- Best long-term ceiling for profiling and engine integration.

Cons:

- Highest complexity.
- Highest maintenance cost.
- Premature unless profiling proves Lua cannot hit target behavior.

## Recommended decision

Choose Option B as the architectural hedge, but implement v1 as Option A in practice.

Meaning:

- Design the Lua modules so a future Java helper can be inserted cleanly.
- Do not start with Java patches unless measured evidence demands them.
- Keep a list of candidate ZombieBuddy enhancements ready for escalation.
- Treat ZombieBuddy as a reserved optimization and observability lever, not as a default dependency.

## Candidate ZombieBuddy follow-ups if Lua needs help later

- Java helper for enumerating nearby same-Z reachable squares and source objects in one call.
- Java-side counters for inventory refresh hot paths.
- Patch point to expose a cleaner container-dirty signal.
- Java helper for cheap item-type counting over nearby source inventories.
- Debug/profiling panel or log hooks for proximity query timings.

## Current recommendation

Use ZombieBuddy as an optional second-stage optimization and observability tool, not as the default implementation path.

## Source-truth proof points

- ZombieBuddy is a real Java agent and runtime patching framework for Project Zomboid, as documented in `ZombieBuddy/README.md`.
- Project Zomboid itself is a mixed Java and Lua runtime in this workspace, with Java sources under `PZCodebase/Java/source` and Lua sources under `PZCodebase/Lua`.
- The maintained mod should therefore assume Lua-first with codebase-backed escape hatches to Java, not Java-first by instinct.
