-- ProxScanner: OnTick-driven budgeted scanning state machine.
-- Drives discovery across frames within a configurable ms budget.
-- States: idle → scanning → ready. New epoch cancels active scan.

local ProxState = require("ProxInventory/ProxState")
local ProxKeys = require("ProxInventory/ProxKeys")
local ProxNeighborhood = require("ProxInventory/ProxNeighborhood")
local ProxDiscovery = require("ProxInventory/ProxDiscovery")
local ProxCounters = require("ProxInventory/ProxCounters")

local ProxScanner = {}

-- Main tick handler. Called every frame from ProxInit.
-- Returns: scanCompleted (bool) - true on the tick a scan finishes
function ProxScanner.onTick(state, config, counters, getPlayerFn, getTimestamp)
    local playerObj = getPlayerFn()
    if not playerObj then return false end

    -- Square change detection
    local changed, currentSquare = ProxNeighborhood.detectSquareChange(playerObj, state)
    if changed then
        ProxScanner.onSquareChange(state, config, counters, playerObj, getTimestamp)
    end

    -- Process scan if active
    if state.scan.status == "scanning" then
        local completed = ProxScanner.processScanTick(state, config, counters, getTimestamp)
        return completed
    end

    return false
end

-- Handle player square change: rebuild neighborhood, start new scan.
function ProxScanner.onSquareChange(state, config, counters, playerObj, getTimestamp)
    -- Cancel in-progress scan if any
    if state.scan.status == "scanning" then
        ProxCounters.increment(counters, "scanCancels")
    end

    -- Bump epoch
    ProxState.bumpEpoch(state)
    ProxCounters.increment(counters, "neighborhoodRebuilds")

    -- Rebuild neighborhood
    ProxNeighborhood.buildNeighborhood(playerObj, state, config)

    -- Queue all active squares for scanning
    local squareKeys = {}
    for key, _ in pairs(state.activeSquares) do
        squareKeys[#squareKeys + 1] = key
    end

    -- Start scan
    ProxState.startScan(state, squareKeys)
    state.scan.tickStartMs = getTimestamp()
end

-- Process one tick's worth of scan work within budget.
-- Returns: completed (bool)
function ProxScanner.processScanTick(state, config, counters, getTimestamp)
    local scan = state.scan
    local startMs = getTimestamp()
    scan.tickStartMs = startMs

    while scan.squareQueueIdx <= #scan.squareQueue do
        local squareKey = scan.squareQueue[scan.squareQueueIdx]
        local sqData = state.activeSquares[squareKey]

        if sqData == nil then
            -- Square was removed (edge case: stale queue entry)
            scan.squareQueueIdx = scan.squareQueueIdx + 1
        else
            local done, _ = ProxDiscovery.discoverSquare(
                sqData.sq, squareKey, scan, config, getTimestamp
            )

            if done then
                scan.squareQueueIdx = scan.squareQueueIdx + 1
                scan.objectIdx = 0
                scan.objectPhase = "worldItems"
                ProxCounters.increment(counters, "discoveryScans")
            else
                -- Budget exhausted mid-square, resume next tick
                break
            end
        end

        -- Budget check between squares
        if (getTimestamp() - startMs) >= scan.budgetMs then
            break
        end
    end

    scan.ticksElapsed = scan.ticksElapsed + 1
    ProxCounters.increment(counters, "scanTicksTotal")

    -- Check for budget overrun
    local totalElapsed = getTimestamp() - startMs
    if totalElapsed > scan.budgetMs then
        ProxCounters.increment(counters, "scanBudgetOverruns")
    end

    -- Check if scan complete
    if scan.squareQueueIdx > #scan.squareQueue then
        ProxState.completeScan(state)
        ProxCounters.increment(counters, "scanCompletions")
        ProxCounters.updateWorst(counters, "worstScanTicksObserved", scan.ticksElapsed)

        -- Track density
        local sourceCount = 0
        for _ in pairs(state.sources) do sourceCount = sourceCount + 1 end
        ProxCounters.updateWorst(counters, "worstSourceCountObserved", sourceCount)

        return true
    end

    return false
end

-- Force a full rescan of the current neighborhood (external trigger).
function ProxScanner.forceRescan(state, config, counters, getTimestamp)
    if state.scan.status == "scanning" then
        ProxCounters.increment(counters, "scanCancels")
    end

    local squareKeys = {}
    for key, _ in pairs(state.activeSquares) do
        squareKeys[#squareKeys + 1] = key
    end

    ProxState.startScan(state, squareKeys)
    state.scan.tickStartMs = getTimestamp()
end

return ProxScanner
