# Git Workflow

## Core rule

Each implementation phase should be a Git commit.

## Why

This project is performance-sensitive and conflict-sensitive enough that we need clean history for bisection, regression hunting, and profiler comparison.

## Commit policy

- One commit per planned phase.
- Do not mix unrelated cleanup into a phase commit.
- If a phase needs preparatory refactors, either fold them into that phase cleanly or create an explicit prerequisite commit with a narrow message.
- Keep profiler and benchmark changes close to the phase they validate so before/after analysis stays meaningful.

## Recommended commit shape

- `phase-00: initialize maintained mod repo and scope rules`
- `phase-01: define cache-oriented data model`
- `phase-02: implement bounded spatial membership`
- `phase-03: implement square discovery and invalidation`
- `phase-04: implement query paths over cached sources`
- `phase-05: add lazy aggregate count acceleration`
- `phase-06: integrate with narrow low-conflict hooks`
- `phase-07: enforce exclusions and safety rules`
- `phase-08: add instrumentation and profiling`
- `phase-09: add benchmark harness and edge-case verification`

## Repository posture

- This mod lives in its own Git repo under `GameMods/PZMods/ProximityInventoryLocal`.
- The nested repo is intentional so the mod can evolve independently from the larger workspace.

## Profiling and commit history

- Each performance-sensitive phase should either add or update profiler coverage for its new hot paths.
- Phase commits should be profiler-comparable where possible.
- If an optimization changes behavior materially, capture that in the commit message and profiler notes.

## Exit criteria

- The repo is initialized.
- The commit policy is documented.
- Future work can be bisected cleanly by phase.