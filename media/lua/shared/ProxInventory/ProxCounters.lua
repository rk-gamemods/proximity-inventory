-- ProxCounters: Always-on cheap runtime counters (Tier 0).
-- Incrementing integers. Zero overhead. No opt-in needed.

local ProxCounters = {}

function ProxCounters.new()
    return {
        -- Spatial (Phase 02)
        neighborhoodRebuilds = 0,
        -- Discovery/Scanner (Phase 03)
        targetedDirties = 0,
        fallbackDirties = 0,
        discoveryScans = 0,
        eventFilterHits = 0,
        eventFilterMisses = 0,
        scanCompletions = 0,
        scanCancels = 0,
        scanTicksTotal = 0,
        scanBudgetOverruns = 0,
        -- Aggregation (Phase 05)
        aggregateBuilds = 0,
        aggregateCacheHits = 0,
        aggregateCacheMisses = 0,
        -- Integration (Phase 06)
        refreshListenerCalls = 0,
        virtualTabInjections = 0,
        materializeCount = 0,
        worstMaterializedItems = 0,
        -- Materializer delta engine
        matEpochSkips = 0,
        matMovementSkips = 0,
        matFullRebuilds = 0,
        matCountDriftRebuilds = 0,
        matContentDrifts = 0,
        matIncrementalBuilds = 0,
        matNoOpDiffs = 0,
        matBudgetPauses = 0,
        -- Settle timer
        settleResets = 0,
        settleCompletions = 0,
        -- Density tracking
        worstItemCountObserved = 0,
        worstSourceCountObserved = 0,
        worstScanTicksObserved = 0,
        -- Adaptive budget
        adaptiveBudgetBumps = 0,
        adaptiveBudgetDecays = 0,
        worstEffectiveBudgetMs = 0,
    }
end

function ProxCounters.increment(counters, name, amount)
    amount = amount or 1
    counters[name] = (counters[name] or 0) + amount
end

function ProxCounters.updateWorst(counters, name, value)
    if value > (counters[name] or 0) then
        counters[name] = value
    end
end

function ProxCounters.reset(counters)
    for k, _ in pairs(counters) do
        counters[k] = 0
    end
end

return ProxCounters
