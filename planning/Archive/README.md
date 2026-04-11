# Planning Index

This folder breaks the initial architecture plan into smaller documents that can be refined independently.

## Overview

- [goals-overview.md](goals-overview.md)
- [zombiebuddy-options.md](zombiebuddy-options.md)
- [codebase-truth-reference.md](codebase-truth-reference.md)
- [testing-without-game.md](testing-without-game.md)
- [profiling-strategy.md](profiling-strategy.md)
- [git-workflow.md](git-workflow.md)

## Phase Plans

- [phase-00-fork-and-scope.md](phase-00-fork-and-scope.md)
- [phase-01-data-model.md](phase-01-data-model.md)
- [phase-02-spatial-membership.md](phase-02-spatial-membership.md)
- [phase-03-square-discovery-and-invalidation.md](phase-03-square-discovery-and-invalidation.md)
- [phase-04-query-algorithm.md](phase-04-query-algorithm.md)
- [phase-05-item-count-acceleration.md](phase-05-item-count-acceleration.md)
- [phase-06-conflict-minimizing-integration.md](phase-06-conflict-minimizing-integration.md)
- [phase-07-safety-rules-and-exclusions.md](phase-07-safety-rules-and-exclusions.md)
- [phase-08-instrumentation-and-health-checks.md](phase-08-instrumentation-and-health-checks.md)
- [phase-09-benchmark-and-edge-case-verification.md](phase-09-benchmark-and-edge-case-verification.md)

## Recommended refinement order

1. Goals and non-goals.
2. Git and commit policy.
3. Profiling strategy.
4. ZombieBuddy decision.
5. Data model and spatial membership.
6. Invalidation model.
7. Query path and aggregation.
8. Integration hooks.
9. Instrumentation and benchmark plan.

## Current architectural position

- Preferred default path: Lua-first implementation with a bounded 9-square cache model.
- Preferred default path: no ZombieBuddy in v1.
- Preferred escalation path: add ZombieBuddy only if profiling proves Lua-level hooks, observability, or hot-path cost are insufficient.
- Hard rule: do not reuse the Workshop `ProximityInventory` mod id in the maintained copy.
- Hard rule: every implementation module should list the Project Zomboid source files and symbols it is grounded on before coding begins.
- Hard rule: implementation proceeds as one Git commit per phase so profiling and regressions can be bisected cleanly.
