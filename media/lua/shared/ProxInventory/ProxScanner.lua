-- ProxScanner: OnTick-driven budgeted scanning state machine.
-- Drives discovery across frames within a configurable ms budget.
-- States: idle → scanning → ready. New epoch cancels active scan.
-- Adaptive: widens budget on repeated cancels, decays on completions.

local ProxState = require("ProxInventory/ProxState")
local ProxKeys = require("ProxInventory/ProxKeys")
local ProxNeighborhood = require("ProxInventory/ProxNeighborhood")
local ProxDiscovery = require("ProxInventory/ProxDiscovery")
local ProxCounters = require("ProxInventory/ProxCounters")
local ProxProfiler = require("ProxInventory/ProxProfiler")

local ProxScanner = {}

local function hasEntries(tbl)
    if tbl == nil then return false end
    for _ in pairs(tbl) do
        return true
    end
    return false
end

-- Clamp a budget value within hard bounds.
local function clampBudget(ms, config)
    local floor = config.SCAN_BUDGET_MIN_MS or 1
    local ceil = config.SCAN_BUDGET_MAX_MS or 8
    if ms < floor then return floor end
    if ms > ceil then return ceil end
    return ms
end

-- Apply adaptive budget bump after a scan cancel.
-- Only acts when adaptive mode is enabled and cancel threshold is met.
local function adaptBudgetOnCancel(scan, config, counters)
    if not config.SCAN_BUDGET_ADAPTIVE then return end
    scan.consecutiveCancels = scan.consecutiveCancels + 1
    local threshold = config.ADAPTIVE_CANCEL_THRESHOLD or 3
    if scan.consecutiveCancels >= threshold then
        local bumpMs = config.ADAPTIVE_BUMP_MS or 1
        local newBudget = scan.effectiveBudgetMs + bumpMs
        newBudget = clampBudget(newBudget, config)
        if newBudget > scan.effectiveBudgetMs then
            scan.effectiveBudgetMs = newBudget
            ProxCounters.increment(counters, "adaptiveBudgetBumps")
            ProxCounters.updateWorst(counters, "worstEffectiveBudgetMs", newBudget)
        end
        scan.consecutiveCancels = 0 -- reset after applying bump
    end
end

-- Decay effective budget toward baseline after a successful completion.
local function adaptBudgetOnComplete(scan, config, counters)
    if not config.SCAN_BUDGET_ADAPTIVE then return end
    scan.consecutiveCancels = 0
    if scan.effectiveBudgetMs > scan.baseBudgetMs then
        local decayMs = config.ADAPTIVE_DECAY_MS or 0.5
        local newBudget = scan.effectiveBudgetMs - decayMs
        if newBudget < scan.baseBudgetMs then
            newBudget = scan.baseBudgetMs
        end
        newBudget = clampBudget(newBudget, config)
        scan.effectiveBudgetMs = newBudget
        ProxCounters.increment(counters, "adaptiveBudgetDecays")
    end
end

-- Check if the player is actively moving (sub-tile detection).
-- Falls back to false if the API is unavailable (testing or older PZ builds).
local function isMoving(playerObj, config)
    if not config.SETTLE_CHECK_MOVEMENT then return false end
    if playerObj.isPlayerMoving then
        return playerObj:isPlayerMoving()
    end
    return false
end

-- Main tick handler. Called every frame from ProxInit.
-- Returns: scanCompleted (bool) - true on the tick a scan finishes
function ProxScanner.onTick(state, config, counters, getPlayerFn, getTimestamp)
    local playerObj = getPlayerFn()
    if not playerObj then return false end

    -- Vehicle pause: skip all scanning while driving.
    -- Without this, rapid square changes while driving cause a runaway
    -- rebuild-cancel loop that progressively increases CPU cost per tick.
    if playerObj.getVehicle and playerObj:getVehicle() ~= nil then
        if state.scan.status == "scanning" then
            ProxState.cancelScan(state)
            ProxCounters.increment(counters, "vehiclePauses")
        end
        state.settleTicks = 0
        state.settled = false
        return false
    end

    -- Square change detection
    local changed, currentSquare = ProxNeighborhood.detectSquareChange(playerObj, state)
    if changed then
        -- Rebuild neighborhood immediately (stale-while-building uses previous data)
        ProxScanner.onSquareChange(state, config, counters, playerObj, getTimestamp)
        -- Reset settle: player just moved to a new tile
        state.settleTicks = 0
        state.settled = false
        return false
    end

    -- Settle gate: wait for player to stop moving before scanning
    local required = config.SETTLE_TICKS_REQUIRED or 0
    if required > 0 and not state.settled then
        if isMoving(playerObj, config) then
            -- Player is still moving on the same tile (sub-tile drift)
            if state.settleTicks > 0 then
                state.settleTicks = 0
                ProxCounters.increment(counters, "settleResets")
            end
            return false
        end

        state.settleTicks = state.settleTicks + 1
        if state.settleTicks < required then
            return false -- still waiting
        end

        -- Settled! Start the scan now (if neighborhood was built but scan deferred)
        state.settled = true
        ProxCounters.increment(counters, "settleCompletions")

        -- If we have a pending neighborhood but no active scan, start one
        if state.scan.status == "idle" and hasEntries(state.activeSquares) then
            local squareKeys = {}
            for key, _ in pairs(state.activeSquares) do
                squareKeys[#squareKeys + 1] = key
            end
            ProxState.startScan(state, squareKeys)
            state.scan.tickStartMs = getTimestamp()
        end
    end

    -- Process scan if active
    if state.scan.status == "scanning" then
        local completed = ProxScanner.processScanTick(state, config, counters, getTimestamp)
        return completed
    end

    return false
end

-- Handle player square change: rebuild neighborhood, defer scan if settle required.
function ProxScanner.onSquareChange(state, config, counters, playerObj, getTimestamp)
    -- Cancel in-progress scan if any
    if state.scan.status == "scanning" then
        ProxCounters.increment(counters, "scanCancels")
        adaptBudgetOnCancel(state.scan, config, counters)
    end

    -- Bump epoch
    ProxState.bumpEpoch(state)
    ProxCounters.increment(counters, "neighborhoodRebuilds")

    -- Rebuild neighborhood (always immediate for stale-while-building)
    ProxProfiler.startTimer("NeighborhoodRebuild", getTimestamp)
    ProxNeighborhood.buildNeighborhood(playerObj, state, config)
    ProxProfiler.stopTimer("NeighborhoodRebuild", getTimestamp)

    -- If settle is required, just cancel the current scan and let the settle
    -- gate in onTick start the scan after the player stops moving.
    local required = config.SETTLE_TICKS_REQUIRED or 0
    if required > 0 then
        -- Cancel scan to idle; onTick settle gate will start it later
        ProxState.cancelScan(state)
        return
    end

    -- No settle required: start scan immediately (original behavior)
    local squareKeys = {}
    for key, _ in pairs(state.activeSquares) do
        squareKeys[#squareKeys + 1] = key
    end
    ProxState.startScan(state, squareKeys)
    state.scan.tickStartMs = getTimestamp()
end

-- Process one tick's worth of scan work within budget.
-- Uses effectiveBudgetMs (adaptive) instead of raw budgetMs.
-- Returns: completed (bool)
function ProxScanner.processScanTick(state, config, counters, getTimestamp)
    ProxProfiler.startTimer("ScanTick", getTimestamp)

    local function finish(completed)
        ProxProfiler.stopTimer("ScanTick", getTimestamp)
        return completed
    end

    local scan = state.scan
    local startMs = getTimestamp()
    scan.tickStartMs = startMs
    -- Use adaptive effective budget for all budget checks this tick
    local activeBudget = scan.effectiveBudgetMs
    scan.budgetMs = activeBudget  -- ProxDiscovery reads scan.budgetMs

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
        if (getTimestamp() - startMs) >= activeBudget then
            break
        end
    end

    scan.ticksElapsed = scan.ticksElapsed + 1
    ProxCounters.increment(counters, "scanTicksTotal")

    -- Check for budget overrun
    local totalElapsed = getTimestamp() - startMs
    if totalElapsed > activeBudget then
        ProxCounters.increment(counters, "scanBudgetOverruns")
    end

    -- Check if scan complete
    if scan.squareQueueIdx > #scan.squareQueue then
        ProxState.completeScan(state)
        ProxCounters.increment(counters, "scanCompletions")
        ProxCounters.updateWorst(counters, "worstScanTicksObserved", scan.ticksElapsed)
        adaptBudgetOnComplete(scan, config, counters)

        -- Track density
        local sourceCount = 0
        for _ in pairs(state.sources) do sourceCount = sourceCount + 1 end
        ProxCounters.updateWorst(counters, "worstSourceCountObserved", sourceCount)

        return finish(true)
    end

    return finish(false)
end

-- Force a full rescan of the current neighborhood (external trigger).
function ProxScanner.forceRescan(state, config, counters, getTimestamp)
    if state.scan.status == "scanning" then
        ProxCounters.increment(counters, "scanCancels")
        adaptBudgetOnCancel(state.scan, config, counters)
    end

    local squareKeys = {}
    for key, _ in pairs(state.activeSquares) do
        squareKeys[#squareKeys + 1] = key
    end

    ProxState.startScan(state, squareKeys)
    state.scan.tickStartMs = getTimestamp()
end

return ProxScanner
