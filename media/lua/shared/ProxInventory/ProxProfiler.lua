-- ProxProfiler: Tier 1 timers, Tier 2 reports, batch timing helpers.
-- Only active when ProxConfig.PROFILING_TIER >= 1 (timers) or >= 2 (reports).

local ProxConfig = require("ProxInventory/ProxConfig")
local ProxSettings = require("ProxInventory/ProxSettings")

local ProxProfiler = {}

local function hasEntries(tbl)
    if tbl == nil then return false end
    for _ in pairs(tbl) do
        return true
    end
    return false
end

local function formatMs(value)
    value = tonumber(value) or 0
    return string.format("%.2f", value)
end

local function countEntries(tbl)
    local count = 0
    if tbl == nil then return count end
    for _ in pairs(tbl) do
        count = count + 1
    end
    return count
end

local function getLiveSourceTable(state)
    if not state or not state.scan then return {} end
    if state.scan.status == "scanning" then
        return state.scan.lastCompleteSources or {}
    end
    return state.sources or {}
end

local function getTimerStatsArray()
    local entries = {}
    for name, stats in pairs(ProxProfiler.timerStats) do
        entries[#entries + 1] = {
            name = name,
            count = stats.count,
            totalMs = stats.totalMs,
            avgMs = stats.avgMs,
            maxMs = stats.maxMs,
            lastMs = stats.lastMs,
            recentAvgMs = stats.recentAvgMs or stats.avgMs,
        }
    end
    table.sort(entries, function(a, b)
        if a.totalMs == b.totalMs then
            return a.name < b.name
        end
        return a.totalMs > b.totalMs
    end)
    return entries
end

-- Timer storage (Tier 1)
ProxProfiler.timerStarts = {}
ProxProfiler.timerStats = {}

-- Rolling window size for recent average calculation.
local RING_SIZE = 32

local function newTimerStats()
    return {
        count = 0,
        totalMs = 0,
        avgMs = 0,
        maxMs = 0,
        lastMs = 0,
        -- Rolling window for recent average
        ring = {},       -- circular buffer of recent samples
        ringIdx = 0,     -- next write position (0-based, wraps at RING_SIZE)
        ringCount = 0,   -- number of valid entries (capped at RING_SIZE)
        recentAvgMs = 0, -- avg of ring buffer entries
    }
end

-- Start a named timer.
function ProxProfiler.startTimer(name, getTimestamp)
    if ProxSettings.getProfilingTier(ProxConfig) < 1 then return end
    ProxProfiler.timerStarts[name] = getTimestamp()
end

-- Stop a named timer, accumulate duration.
function ProxProfiler.stopTimer(name, getTimestamp)
    if ProxSettings.getProfilingTier(ProxConfig) < 1 then return 0 end
    local startMs = ProxProfiler.timerStarts[name]
    if not startMs then return 0 end
    local elapsed = getTimestamp() - startMs
    ProxProfiler.timerStarts[name] = nil

    local stats = ProxProfiler.timerStats[name]
    if not stats then
        stats = newTimerStats()
        ProxProfiler.timerStats[name] = stats
    end

    stats.count = stats.count + 1
    stats.totalMs = stats.totalMs + elapsed
    stats.lastMs = elapsed
    if elapsed > stats.maxMs then
        stats.maxMs = elapsed
    end
    stats.avgMs = stats.totalMs / stats.count

    -- Update rolling window
    local idx = stats.ringIdx
    stats.ring[idx] = elapsed
    stats.ringIdx = (idx + 1) % RING_SIZE
    if stats.ringCount < RING_SIZE then
        stats.ringCount = stats.ringCount + 1
    end
    -- Compute recent average from ring
    local sum = 0
    for i = 0, stats.ringCount - 1 do
        sum = sum + (stats.ring[i] or 0)
    end
    stats.recentAvgMs = sum / stats.ringCount

    return elapsed
end

-- Batch timing: run fn N times, return average ms per call.
function ProxProfiler.batchTime(fn, iterations, getTimestamp)
    local startMs = getTimestamp()
    for _ = 1, iterations do fn() end
    local totalMs = getTimestamp() - startMs
    return totalMs / iterations
end

function ProxProfiler.getTimerStats()
    return ProxProfiler.timerStats
end

function ProxProfiler.buildOverlayLines(state, counters, matState)
    local lines = {}
    local function add(line)
        lines[#lines + 1] = line
    end

    if not state or not counters then
        add("Proximity Profiler: waiting for init")
        return lines
    end

    local activeSquareCount = countEntries(state.activeSquares)
    local liveSourceCount = countEntries(getLiveSourceTable(state))
    local aggregate = state.aggregate or {}
    local scan = state.scan or {}

    add("Proximity Profiler")
    add("epoch " .. tostring(state.epoch) .. " | scan " .. tostring(scan.status) .. " | squares " .. tostring(activeSquareCount) .. " | sources " .. tostring(liveSourceCount))
    add("items " .. tostring(aggregate.totalItemCount or 0) .. " | materialized " .. tostring(counters.worstMaterializedItems or 0) .. " | refresh " .. tostring(counters.refreshListenerCalls or 0))
    add("budget " .. formatMs(scan.effectiveBudgetMs or scan.budgetMs or 0) .. "ms | settle " .. tostring(counters.settleCompletions or 0) .. "/" .. tostring(counters.settleResets or 0))
    add("adaptive +" .. tostring(counters.adaptiveBudgetBumps or 0) .. " / -" .. tostring(counters.adaptiveBudgetDecays or 0) .. " | worst budget " .. formatMs(counters.worstEffectiveBudgetMs or 0) .. "ms")

    -- Materializer state
    if matState then
        add("mat " .. tostring(matState.phase) .. " | budget " .. formatMs(matState.currentBudgetMs) .. "ms | items " .. tostring(matState.itemCount)
            .. " | skips e=" .. tostring(counters.matEpochSkips or 0) .. " m=" .. tostring(counters.matMovementSkips or 0)
            .. " | pauses " .. tostring(counters.matBudgetPauses or 0))
    end

    local timerEntries = getTimerStatsArray()
    if #timerEntries == 0 then
        add("timers: no samples yet")
        return lines
    end

    add("timers:")
    local limit = math.min(#timerEntries, 5)
    for i = 1, limit do
        local entry = timerEntries[i]
        add("  " .. entry.name .. " avg=" .. formatMs(entry.avgMs) .. " recent=" .. formatMs(entry.recentAvgMs) .. " max=" .. formatMs(entry.maxMs) .. " n=" .. tostring(entry.count))
    end

    return lines
end

-- Generate Tier 2 profiling report.
function ProxProfiler.generateReport(state, counters, getTimestamp)
    if ProxSettings.getProfilingTier(ProxConfig) < 2 then return nil end

    local scan = state.scan
    local agg = state.aggregate
    local lines = {}
    local function add(line) lines[#lines + 1] = line end

    add("=== ProxInventory Profiling Report ===")
    add("Version: " .. ProxConfig.VERSION)
    add("Runtime profiling enabled: " .. tostring(ProxSettings.isProfilingEnabled()))
    add("Profiler overlay visible: " .. tostring(ProxSettings.isProfilerOverlayVisible()))
    add("Virtual source highlighting: " .. tostring(ProxSettings.shouldHighlightSourcesWhenVirtualSelected()))
    add("Epoch: " .. tostring(state.epoch))
    add("Player square: " .. tostring(state.playerSquareKey or "none"))

    -- Active squares
    local sqCount = 0
    for _ in pairs(state.activeSquares) do sqCount = sqCount + 1 end
    add("Active squares: " .. tostring(sqCount))

    -- Counters: iterate dynamically so new counters appear automatically
    add("")
    add("--- Counters ---")
    local counterNames = {}
    for k, _ in pairs(counters) do
        counterNames[#counterNames + 1] = k
    end
    table.sort(counterNames)
    for _, name in ipairs(counterNames) do
        add(name .. ": " .. tostring(counters[name]))
    end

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

    -- Source breakdown by category
    local liveSources = getLiveSourceTable(state)
    if hasEntries(liveSources) then
        local catStats = {} -- { [category] = { sources, items } }
        for _, source in pairs(liveSources) do
            local cat = source.category or source.sourceType or "unknown"
            if not catStats[cat] then
                catStats[cat] = { sources = 0, items = 0 }
            end
            catStats[cat].sources = catStats[cat].sources + 1
            catStats[cat].items = catStats[cat].items + (source.lastKnownItemCount or 0)
        end
        local catNames = {}
        for k, _ in pairs(catStats) do catNames[#catNames + 1] = k end
        table.sort(catNames)
        add("")
        add("--- Sources by Category ---")
        local totalItems = agg.totalItemCount or 0
        for _, cat in ipairs(catNames) do
            local cs = catStats[cat]
            local pct = totalItems > 0 and string.format("%.0f%%", (cs.items / totalItems) * 100) or "0%"
            add(cat .. ": " .. tostring(cs.sources) .. " sources, " .. tostring(cs.items) .. " items (" .. pct .. ")")
        end

        -- Worst sources by item count (top 5)
        local sourceList = {}
        for _, source in pairs(liveSources) do
            sourceList[#sourceList + 1] = source
        end
        table.sort(sourceList, function(a, b) return (a.lastKnownItemCount or 0) > (b.lastKnownItemCount or 0) end)
        if #sourceList > 0 then
            add("")
            add("--- Top Sources by Item Count ---")
            local topN = math.min(#sourceList, 5)
            for i = 1, topN do
                local s = sourceList[i]
                add((s.displayName or s.sourceKey) .. " [" .. (s.category or s.sourceType) .. "]: " .. tostring(s.lastKnownItemCount) .. " items")
            end
        end
    end

    if hasEntries(ProxProfiler.timerStats) then
        add("")
        add("--- Timers ---")
        for _, timer in ipairs(getTimerStatsArray()) do
            add(timer.name
                .. ": total=" .. formatMs(timer.totalMs)
                .. " avg=" .. formatMs(timer.avgMs)
                .. " recent=" .. formatMs(timer.recentAvgMs)
                .. " max=" .. formatMs(timer.maxMs)
                .. " last=" .. formatMs(timer.lastMs)
                .. " count=" .. tostring(timer.count))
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
    print("[ProxInventory] Runtime profiling: " .. flag(ProxSettings.isProfilingEnabled()))
    print("[ProxInventory] Profiling: tier" .. tostring(ProxSettings.getProfilingTier(config)))
end

-- Reset timer accumulators.
function ProxProfiler.resetTimers()
    ProxProfiler.timerStarts = {}
    ProxProfiler.timerStats = {}
end

---------------------------------------------------------------------------
-- Snapshot: save current stats for later comparison
---------------------------------------------------------------------------

ProxProfiler.snapshots = {}

-- Save a named snapshot of current timer stats and counters.
-- Returns the snapshot table.
function ProxProfiler.saveSnapshot(name, counters)
    local timerSnap = {}
    for timerName, stats in pairs(ProxProfiler.timerStats) do
        timerSnap[timerName] = {
            count = stats.count,
            totalMs = stats.totalMs,
            avgMs = stats.avgMs,
            maxMs = stats.maxMs,
            lastMs = stats.lastMs,
            recentAvgMs = stats.recentAvgMs,
        }
    end
    local counterSnap = {}
    if counters then
        for k, v in pairs(counters) do
            counterSnap[k] = v
        end
    end
    local snap = {
        name = name,
        timers = timerSnap,
        counters = counterSnap,
    }
    ProxProfiler.snapshots[name] = snap
    return snap
end

-- Get a named snapshot, or nil.
function ProxProfiler.getSnapshot(name)
    return ProxProfiler.snapshots[name]
end

-- List all snapshot names.
function ProxProfiler.listSnapshots()
    local names = {}
    for k, _ in pairs(ProxProfiler.snapshots) do
        names[#names + 1] = k
    end
    table.sort(names)
    return names
end

-- Clear all snapshots.
function ProxProfiler.clearSnapshots()
    ProxProfiler.snapshots = {}
end

return ProxProfiler
