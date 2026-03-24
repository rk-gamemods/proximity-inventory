-- ProxProfiler: Tier 1 timers, Tier 2 reports, batch timing helpers.
-- Only active when ProxConfig.PROFILING_TIER >= 1 (timers) or >= 2 (reports).

local ProxConfig = require("ProxInventory/ProxConfig")
local ProxCounters = require("ProxInventory/ProxCounters")

local ProxProfiler = {}

-- Timer storage (Tier 1)
ProxProfiler.timers = {}
ProxProfiler.timerCounts = {}

-- Start a named timer.
function ProxProfiler.startTimer(name, getTimestamp)
    if ProxConfig.PROFILING_TIER < 1 then return end
    ProxProfiler.timers[name] = getTimestamp()
end

-- Stop a named timer, accumulate duration.
function ProxProfiler.stopTimer(name, getTimestamp)
    if ProxConfig.PROFILING_TIER < 1 then return 0 end
    local startMs = ProxProfiler.timers[name]
    if not startMs then return 0 end
    local elapsed = getTimestamp() - startMs
    ProxProfiler.timers[name] = nil
    ProxProfiler.timerCounts[name] = (ProxProfiler.timerCounts[name] or 0) + elapsed
    return elapsed
end

-- Batch timing: run fn N times, return average ms per call.
function ProxProfiler.batchTime(fn, iterations, getTimestamp)
    local startMs = getTimestamp()
    for _ = 1, iterations do fn() end
    local totalMs = getTimestamp() - startMs
    return totalMs / iterations
end

-- Generate Tier 2 profiling report.
function ProxProfiler.generateReport(state, counters, getTimestamp)
    if ProxConfig.PROFILING_TIER < 2 then return nil end

    local scan = state.scan
    local agg = state.aggregate
    local lines = {}
    local function add(line) lines[#lines + 1] = line end

    add("=== ProxInventory Profiling Report ===")
    add("Version: " .. ProxConfig.VERSION)
    add("Epoch: " .. tostring(state.epoch))
    add("Player square: " .. tostring(state.playerSquareKey or "none"))

    -- Active squares
    local sqCount = 0
    for _ in pairs(state.activeSquares) do sqCount = sqCount + 1 end
    add("Active squares: " .. tostring(sqCount))

    add("")
    add("--- Counters ---")
    add("Neighborhood rebuilds: " .. tostring(counters.neighborhoodRebuilds))
    add("Discovery scans: " .. tostring(counters.discoveryScans))
    add("Scan completions: " .. tostring(counters.scanCompletions))
    add("Scan cancels: " .. tostring(counters.scanCancels))
    add("Scan ticks total: " .. tostring(counters.scanTicksTotal))
    add("Scan budget overruns: " .. tostring(counters.scanBudgetOverruns))
    add("Targeted dirties: " .. tostring(counters.targetedDirties))
    add("Fallback dirties: " .. tostring(counters.fallbackDirties))
    add("Event filter hits: " .. tostring(counters.eventFilterHits))
    add("Event filter misses: " .. tostring(counters.eventFilterMisses))
    add("Aggregate builds: " .. tostring(counters.aggregateBuilds))
    add("Aggregate cache hits: " .. tostring(counters.aggregateCacheHits))
    add("Aggregate cache misses: " .. tostring(counters.aggregateCacheMisses))
    add("Button injections: " .. tostring(counters.buttonInjections))

    add("")
    add("--- Density ---")
    add("Worst item count: " .. tostring(counters.worstItemCountObserved))
    add("Worst source count: " .. tostring(counters.worstSourceCountObserved))
    add("Worst scan ticks: " .. tostring(counters.worstScanTicksObserved))

    add("")
    add("--- Scanner ---")
    add("Scan status: " .. tostring(scan.status))
    add("Scan epoch: " .. tostring(scan.scanEpoch))
    add("Last complete epoch: " .. tostring(scan.lastCompleteEpoch))
    add("Ticks elapsed (current): " .. tostring(scan.ticksElapsed))
    add("Budget ms: " .. tostring(scan.budgetMs))

    add("")
    add("--- Aggregate ---")
    add("Valid: " .. tostring(agg.valid))
    add("Epoch: " .. tostring(agg.aggregateEpoch))
    add("Total items: " .. tostring(agg.totalItemCount))
    add("Total sources: " .. tostring(agg.totalSourceCount))
    add("Build duration ms: " .. tostring(agg.buildDurationMs))

    -- Timer totals
    if next(ProxProfiler.timerCounts) then
        add("")
        add("--- Timers (cumulative ms) ---")
        for name, total in pairs(ProxProfiler.timerCounts) do
            add(name .. ": " .. tostring(total))
        end
    end

    add("=== End Report ===")
    return table.concat(lines, "\n")
end

-- Print startup health check.
function ProxProfiler.printStartupHealth(config)
    local function flag(val) return val and "ON" or "OFF" end
    print("[ProxInventory] v" .. config.VERSION .. " loaded")
    print("[ProxInventory] Mode: singleplayer")
    print("[ProxInventory] Sources: furniture=" .. flag(config.INCLUDE_FURNITURE_CONTAINERS)
        .. ", corpses=" .. flag(config.INCLUDE_CORPSE_CONTAINERS)
        .. ", worldItems=" .. flag(config.INCLUDE_WORLD_ITEMS)
        .. ", vehicles=" .. flag(config.INCLUDE_VEHICLES))
    print("[ProxInventory] Scan budget: " .. tostring(config.SCAN_BUDGET_MS) .. "ms/tick")
    print("[ProxInventory] Monkey-patches: 0")
    print("[ProxInventory] Profiling: tier" .. tostring(config.PROFILING_TIER))
end

-- Reset timer accumulators.
function ProxProfiler.resetTimers()
    ProxProfiler.timers = {}
    ProxProfiler.timerCounts = {}
end

return ProxProfiler
