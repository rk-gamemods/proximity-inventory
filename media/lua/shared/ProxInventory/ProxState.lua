-- ProxState: All data layer constructors (A, A2, B, C, D) and state management.
-- Canonical definitions - no other module defines these table shapes.

local ProxKeys = require("ProxInventory/ProxKeys")

local ProxState = {}

-- Layer A + A2 + B/C/D combined: Full mod state
function ProxState.new(budgetMs)
    return {
        -- Layer A: Active neighborhood
        epoch = 0,
        playerSquareKey = nil,
        playerSquare = nil,
        activeSquares = {},
        dirty = false,
        lastRebuildMs = 0,
        settleTicks = 0,
        settled = false,

        -- Layer A2: Scan state machine
        scan = ProxState.newScanState(budgetMs or 3),

        -- Layer B/C: Square and source states (populated by scanner)
        squareStates = {},
        sources = {},

        -- Layer D: Aggregate
        aggregate = ProxState.newAggregateState(),
    }
end

-- Layer A2: Scan state machine
function ProxState.newScanState(budgetMs)
    return {
        status = "idle",            -- "idle" | "scanning" | "ready"
        scanEpoch = 0,
        squareQueue = {},
        squareQueueIdx = 1,
        currentSquareKey = nil,
        objectIdx = 0,
        objectPhase = "worldItems", -- "worldItems" | "corpses" | "containers" | "done"
        pendingSquareStates = {},
        pendingSources = {},
        budgetMs = budgetMs or 3,
        baseBudgetMs = budgetMs or 3,
        effectiveBudgetMs = budgetMs or 3,
        consecutiveCancels = 0,
        ticksElapsed = 0,
        tickStartMs = 0,
        lastCompleteSquareStates = nil,
        lastCompleteSources = nil,
        lastCompleteEpoch = -1,
    }
end

-- Layer B: Per-square state
function ProxState.newSquareState(squareKey, square)
    return {
        squareKey = squareKey,
        square = square,
        reachable = true,
        version = 0,
        containers = {},
        corpses = {},
        worldItems = {},
        dirty = false,
        lastDiscoveryReason = "init",
    }
end

-- Layer C: Per-source state
function ProxState.newSourceState(sourceKey, sourceType, squareKey, ref, objRef)
    return {
        sourceKey = sourceKey,
        sourceType = sourceType,
        squareKey = squareKey,
        reachable = true,
        ref = ref,
        objRef = objRef,
        lastKnownItemCount = (sourceType == "worldItem") and 1 or 0,
        lastScannedEpoch = 0,
        dirty = false,
        -- Profiling metadata (populated by ProxDiscovery)
        category = nil,    -- "furniture", "corpse", "worldItem"
        displayName = nil, -- human-readable label from PZ object
    }
end

-- Layer D: Aggregate counts
function ProxState.newAggregateState()
    return {
        aggregateEpoch = -1,
        sourceKeys = {},
        countsByType = {},
        totalItemCount = 0,
        totalSourceCount = 0,
        buildReason = "init",
        builtAtMs = 0,
        buildDurationMs = 0,
        valid = false,
    }
end

-- Epoch management
function ProxState.bumpEpoch(state)
    state.epoch = state.epoch + 1
    state.dirty = true
    return state.epoch
end

-- Scan state transitions
function ProxState.startScan(state, squareKeys)
    local scan = state.scan
    if scan.status == "scanning" then
        -- Previous scan cancelled - keep lastComplete* for stale-while-building
    end
    scan.status = "scanning"
    scan.scanEpoch = state.epoch
    scan.squareQueue = squareKeys
    scan.squareQueueIdx = 1
    scan.currentSquareKey = nil
    scan.objectIdx = 0
    scan.objectPhase = "worldItems"
    scan.pendingSquareStates = {}
    scan.pendingSources = {}
    scan.ticksElapsed = 0
end

function ProxState.completeScan(state)
    local scan = state.scan
    scan.status = "ready"
    scan.lastCompleteSquareStates = scan.pendingSquareStates
    scan.lastCompleteSources = scan.pendingSources
    scan.lastCompleteEpoch = scan.scanEpoch
    scan.pendingSquareStates = {}
    scan.pendingSources = {}
    -- Promote to live state
    state.squareStates = scan.lastCompleteSquareStates
    state.sources = scan.lastCompleteSources
    state.dirty = false
    -- Invalidate aggregate - Phase 05 rebuilds lazily
    state.aggregate.valid = false
end

function ProxState.cancelScan(state)
    local scan = state.scan
    scan.status = "idle"
    scan.pendingSquareStates = {}
    scan.pendingSources = {}
end

-- Get live results (stale-while-building safe)
function ProxState.getLiveSources(state)
    local scan = state.scan
    if scan.status == "scanning" then
        return scan.lastCompleteSources or {}
    end
    return state.sources
end

function ProxState.getLiveSquareStates(state)
    local scan = state.scan
    if scan.status == "scanning" then
        return scan.lastCompleteSquareStates or {}
    end
    return state.squareStates
end

return ProxState
