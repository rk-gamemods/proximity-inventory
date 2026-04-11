-- ProxMaterializer: Chunked delta materializer for the virtual inventory tab.
--
-- Architecture:
--   1. Maintains a SOURCE MANIFEST: hash of { sourceKey → itemCount } from last build
--   2. On each call to tick(), diff live sources against manifest:
--      - Unchanged sources → skip entirely (O(1) per source)
--      - Added/changed sources → queue for incremental append
--      - Removed sources → triggers full rebuild (rare)
--   3. Processes queued work within a per-frame budget (default 2ms, FPS-adaptive)
--   4. Movement gate: skips ALL work while player is moving
--
-- Items are added via ArrayList.add() NOT ItemContainer.AddItem(), so
-- item:getContainer() returns the real source container — vanilla transfer
-- and crafting work transparently.

local ProxState = require("ProxInventory/ProxState")
local ProxCounters = require("ProxInventory/ProxCounters")
local ProxProfiler = require("ProxInventory/ProxProfiler")

local ProxMaterializer = {}

---------------------------------------------------------------------------
-- Materializer state constructor
---------------------------------------------------------------------------

-- Phase values for the build state machine:
--   "idle"       → nothing to do, manifest matches live sources
--   "diffing"    → comparing manifest to live sources (fast, one frame)
--   "clearing"   → clearing container before full rebuild
--   "appending"  → adding items from queued sources within budget
--   "ready"      → build complete, container up to date
function ProxMaterializer.newState()
    return {
        phase = "idle",

        -- Epoch tracking: skip all work when epoch unchanged
        lastBuiltEpoch = -1,

        -- Source manifest: { [sourceKey] = itemCount } from last complete build
        manifest = {},

        -- Build queue: ordered list of sourceKeys to process
        queue = {},
        queueIdx = 1,            -- next index in queue to process
        -- Within-source resume: when a source is partially processed
        sourceItemIdx = 0,       -- 0-based index into current source's items

        -- Running count of items in synthetic container
        itemCount = 0,

        -- Full rebuild flag (set when a source was removed)
        needsFullRebuild = false,

        -- FPS-adaptive budget state
        currentBudgetMs = 2,     -- active budget this tick
        fpsSampleTick = 0,       -- tick counter for periodic FPS sampling

        -- Event-driven content drift: set to true by OnContainerUpdate handler.
        -- Avoids per-tick O(sources) polling — only checks when Java says something changed.
        contentDirty = false,
    }
end

---------------------------------------------------------------------------
-- FPS-adaptive budget
---------------------------------------------------------------------------

-- Sample FPS periodically and adjust materializer budget.
-- Called at most once per N ticks to avoid overhead.
-- config fields used: MAT_BUDGET_MS (default), MAT_BUDGET_*_FPS thresholds
local function adaptBudget(mState, config, getFPSFn)
    if not getFPSFn then
        mState.currentBudgetMs = config.MAT_BUDGET_MS or 2
        return
    end

    -- Sample FPS every N ticks (default 30 = ~0.5s at 60fps)
    mState.fpsSampleTick = mState.fpsSampleTick + 1
    local sampleInterval = config.MAT_FPS_SAMPLE_INTERVAL or 30
    if mState.fpsSampleTick < sampleInterval then return end
    mState.fpsSampleTick = 0

    local fps = getFPSFn()
    if not fps or fps <= 0 then
        mState.currentBudgetMs = config.MAT_BUDGET_MS or 2
        return
    end

    -- Tiered budget based on FPS ranges
    if fps < (config.MAT_FPS_CRITICAL or 30) then
        mState.currentBudgetMs = config.MAT_BUDGET_LOW_MS or 0.5
    elseif fps < (config.MAT_FPS_NORMAL or 45) then
        mState.currentBudgetMs = config.MAT_BUDGET_MED_MS or 1
    elseif fps > (config.MAT_FPS_HIGH or 60) then
        mState.currentBudgetMs = config.MAT_BUDGET_HIGH_MS or 3
    else
        mState.currentBudgetMs = config.MAT_BUDGET_MS or 2
    end
end

---------------------------------------------------------------------------
-- Source-level diffing
---------------------------------------------------------------------------

-- Compare live sources to manifest. Returns:
--   newKeys:          list of sourceKeys that are genuinely new (never in manifest)
--   removedAny:       bool, true if any manifest source is gone
--   changedExisting:  bool, true if any already-manifested source changed item count
--
-- Separating new vs changed is critical: incremental append uses getContainer()
-- matching to remove old items, but transferred items change getContainer() to the
-- destination (e.g. player bag), so the match fails and ghosts remain.  Changed
-- sources MUST go through full rebuild (items:clear()) to avoid this.
local function diffSources(state, mState)
    local liveSources = ProxState.getLiveSources(state)
    local manifest = mState.manifest
    local newKeys = {}
    local removedAny = false
    local changedExisting = false

    -- Track which manifest keys are still alive
    local liveSet = {}

    for sourceKey, source in pairs(liveSources) do
        if source.sourceType == "container" or source.sourceType == "corpse" then
            liveSet[sourceKey] = true
            local srcItems = source.ref and source.ref:getItems()
            local currentCount = srcItems and srcItems:size() or 0
            local knownCount = manifest[sourceKey]

            if knownCount == nil then
                -- Genuinely new source, safe for incremental append
                newKeys[#newKeys + 1] = sourceKey
            elseif knownCount ~= currentCount then
                -- Existing source with count drift — items moved between containers.
                -- Must use full rebuild to avoid getContainer() ghost items.
                changedExisting = true
            end
        end
    end

    -- Check for removals: any manifest key not in liveSet
    for sourceKey, _ in pairs(manifest) do
        if not liveSet[sourceKey] then
            removedAny = true
            break
        end
    end

    return newKeys, removedAny, changedExisting
end

---------------------------------------------------------------------------
-- Core tick: called every OnRefreshInventoryWindowContainers
---------------------------------------------------------------------------

-- Advance the materializer state machine within budget.
-- container: synthetic ItemContainer with :getItems() returning ArrayList
-- state: mod state (ProxState)
-- config: ProxConfig
-- counters: ProxCounters (optional)
-- getTimestamp: function() → ms (monotonic)
-- getFPSFn: function() → number or nil (getAverageFPS wrapper, nil in tests)
-- isMoving: bool, true if player is actively moving
--
-- Returns: phase (string), itemCount (number)
function ProxMaterializer.tick(container, mState, state, config, counters, getTimestamp, getFPSFn, isMoving)
    ProxProfiler.startTimer("MaterializerTick", getTimestamp)

    local function finish(phase, itemCount)
        ProxProfiler.stopTimer("MaterializerTick", getTimestamp)
        return phase, itemCount
    end

    -- MOVEMENT GATE: skip all work while moving
    if isMoving then
        -- If we had a completed build, keep showing it (stale-while-moving)
        -- If we were mid-build, pause — will resume when movement stops
        if counters then
            ProxCounters.increment(counters, "matMovementSkips")
        end
        return finish(mState.phase, mState.itemCount)
    end

    -- Adapt budget based on FPS
    adaptBudget(mState, config, getFPSFn)

    local epoch = state.scan.lastCompleteEpoch
    if epoch < 0 then
        -- No scan has ever completed
        return finish("idle", 0)
    end

    -- EPOCH SHORTCUT: if epoch unchanged AND phase is ready, skip unless
    -- OnContainerUpdate has signalled that container contents may have changed.
    -- When contentDirty is false: O(1) — one boolean check and return.
    -- When contentDirty is true:  O(sources) integer comparisons (getItems():size()
    -- is a Java field read, not iteration) to find which containers changed, then
    -- incremental rebuild of only those containers via diffSources.
    if epoch == mState.lastBuiltEpoch and mState.phase == "ready" then
        if not mState.contentDirty then
            if counters then
                ProxCounters.increment(counters, "matEpochSkips")
            end
            return finish("ready", mState.itemCount)
        end

        -- OnContainerUpdate fired — check which containers actually changed
        mState.contentDirty = false
        local liveSources = ProxState.getLiveSources(state)
        local drifted = false
        for sourceKey, knownCount in pairs(mState.manifest) do
            local source = liveSources[sourceKey]
            if source and source.ref then
                local srcItems = source.ref:getItems()
                local currentCount = srcItems and srcItems:size() or 0
                if currentCount ~= knownCount then
                    drifted = true
                    break
                end
            end
        end
        if not drifted then
            -- False alarm (food rot in a non-proxied container, etc.)
            if counters then
                ProxCounters.increment(counters, "matEpochSkips")
            end
            return finish("ready", mState.itemCount)
        end
        -- Content genuinely changed — force full rebuild to avoid orphaned
        -- items.  Incremental remove relies on getContainer() matching the
        -- source ref, but transferred items change container, leaving stale
        -- refs in the synthetic container.  A full rebuild is the only safe
        -- path when item counts drift between scans.
        mState.needsFullRebuild = true
        mState.phase = "diffing"
        if counters then
            ProxCounters.increment(counters, "matContentDrifts")
        end
    end

    -- New epoch detected: start diffing
    if mState.phase == "idle" or mState.phase == "ready" then
        mState.phase = "diffing"
    end

    local startMs = getTimestamp()
    local budget = mState.currentBudgetMs

    -- PHASE: diffing — compare manifest to live sources
    if mState.phase == "diffing" then
        ProxProfiler.startTimer("Mat:Diff", getTimestamp)
        local newKeys, removedAny, changedExisting = diffSources(state, mState)

        if removedAny or mState.needsFullRebuild or changedExisting then
            -- Source removed, explicit invalidate, OR existing source count changed.
            -- Full rebuild (clear + re-add all) is the only safe path when items
            -- have moved between containers, because getContainer() on transferred
            -- items returns the destination container, not the source we'd match against.
            mState.needsFullRebuild = true
            -- Queue ALL live container/corpse sources
            mState.queue = {}
            mState.manifest = {}
            local liveSources = ProxState.getLiveSources(state)
            for sourceKey, source in pairs(liveSources) do
                if source.sourceType == "container" or source.sourceType == "corpse" then
                    mState.queue[#mState.queue + 1] = sourceKey
                end
            end
            mState.queueIdx = 1
            mState.sourceItemIdx = 0
            mState.phase = "clearing"
            if counters then
                if changedExisting then
                    ProxCounters.increment(counters, "matCountDriftRebuilds")
                end
                ProxCounters.increment(counters, "matFullRebuilds")
            end
        elseif #newKeys > 0 then
            -- Incremental: only append genuinely NEW sources (never in manifest).
            -- Safe because these items have no prior refs in the synthetic container.
            mState.needsFullRebuild = false
            mState.queue = newKeys
            mState.queueIdx = 1
            mState.sourceItemIdx = 0
            mState.phase = "appending"
            if counters then
                ProxCounters.increment(counters, "matIncrementalBuilds")
            end
        else
            -- Nothing changed despite new epoch (sources identical)
            mState.lastBuiltEpoch = epoch
            mState.phase = "ready"
            if counters then
                ProxCounters.increment(counters, "matNoOpDiffs")
            end
            ProxProfiler.stopTimer("Mat:Diff", getTimestamp)
            return finish("ready", mState.itemCount)
        end
        ProxProfiler.stopTimer("Mat:Diff", getTimestamp)
    end

    -- PHASE: clearing — wipe container for full rebuild
    if mState.phase == "clearing" then
        ProxProfiler.startTimer("Mat:Clear", getTimestamp)
        local items = container:getItems()
        items:clear()
        mState.itemCount = 0
        mState.phase = "appending"
        ProxProfiler.stopTimer("Mat:Clear", getTimestamp)
        -- Fall through to appending in same frame
    end

    -- PHASE: appending — add items from queued sources within budget
    if mState.phase == "appending" then
        ProxProfiler.startTimer("Mat:Append", getTimestamp)
        local items = container:getItems()
        local liveSources = ProxState.getLiveSources(state)

        while mState.queueIdx <= #mState.queue do
            local sourceKey = mState.queue[mState.queueIdx]
            local source = liveSources[sourceKey]

            if source and (source.sourceType == "container" or source.sourceType == "corpse") then
                local srcItems = source.ref and source.ref:getItems()

                if srcItems then
                    local srcCount = srcItems:size()

                    -- Incremental path only processes genuinely NEW sources (never
                    -- in manifest), so there are no prior items to remove.  The old
                    -- getContainer()-matching removal code was here but was the root
                    -- cause of ghost items: transferred items change getContainer()
                    -- to the destination container, so the match against source.ref
                    -- failed and stale refs lingered.  Changed-count sources now go
                    -- through the full rebuild path (items:clear()) instead.

                    -- Append items from this source, resumable within budget
                    while mState.sourceItemIdx < srcCount do
                        local item = srcItems:get(mState.sourceItemIdx)
                        if item then
                            items:add(item)
                            mState.itemCount = mState.itemCount + 1
                        end
                        mState.sourceItemIdx = mState.sourceItemIdx + 1

                        -- Budget check every 1000 items (amortize getTimestamp cost)
                        if mState.sourceItemIdx % 1000 == 0 then
                            if (getTimestamp() - startMs) >= budget then
                                -- Pause mid-source, resume next tick
                                if counters then
                                    ProxCounters.increment(counters, "matBudgetPauses")
                                end
                                ProxProfiler.stopTimer("Mat:Append", getTimestamp)
                                return finish("appending", mState.itemCount)
                            end
                        end
                    end

                    -- Source complete — update manifest
                    mState.manifest[sourceKey] = srcCount
                end
            else
                -- Source gone (race) — skip, will be caught in next diff
                mState.manifest[sourceKey] = nil
            end

            -- Move to next queued source
            mState.queueIdx = mState.queueIdx + 1
            mState.sourceItemIdx = 0

            -- Budget check between sources
            if (getTimestamp() - startMs) >= budget then
                if counters then
                    ProxCounters.increment(counters, "matBudgetPauses")
                end
                ProxProfiler.stopTimer("Mat:Append", getTimestamp)
                return finish("appending", mState.itemCount)
            end
        end

        -- All queued sources processed — build complete
        -- Clean manifest of removed sources (full rebuild case)
        if mState.needsFullRebuild then
            local cleanManifest = {}
            local liveSrc = ProxState.getLiveSources(state)
            for sk, count in pairs(mState.manifest) do
                if liveSrc[sk] then
                    cleanManifest[sk] = count
                end
            end
            mState.manifest = cleanManifest
        end

        mState.lastBuiltEpoch = epoch
        mState.phase = "ready"
        mState.needsFullRebuild = false
        mState.contentDirty = false
        mState.queue = {}
        mState.queueIdx = 1
        mState.sourceItemIdx = 0

        if counters then
            ProxCounters.increment(counters, "materializeCount")
            ProxCounters.updateWorst(counters, "worstMaterializedItems", mState.itemCount)
        end
        ProxProfiler.stopTimer("Mat:Append", getTimestamp)
    end

    return finish(mState.phase, mState.itemCount)
end

-- Force a full rebuild on next tick (external trigger, e.g., forceRescan).
function ProxMaterializer.invalidate(mState)
    mState.lastBuiltEpoch = -1
    mState.phase = "idle"
    mState.manifest = {}
    mState.needsFullRebuild = true
    mState.itemCount = 0
    mState.contentDirty = false
end

-- Check if materializer is in a loading state (for UI indicator).
function ProxMaterializer.isLoading(mState)
    return mState.phase == "diffing" or mState.phase == "clearing" or mState.phase == "appending"
end

return ProxMaterializer
