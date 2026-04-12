-- ProxEvents: Object-level event listeners for targeted invalidation.
-- Listens to OnObjectAdded/OnObjectAboutToBeRemoved on active squares only.
-- Listens to OnContainerUpdate to flag content drift for the materializer.
-- Client-side module.

local ProxKeys = require("ProxInventory/ProxKeys")
local ProxCounters = require("ProxInventory/ProxCounters")
local ProxProfiler = require("ProxInventory/ProxProfiler")

local ProxEvents = {}

-- Called from ProxInit with shared references.
-- Returns event handler functions for registration.
function ProxEvents.createHandlers(stateRef, configRef, countersRef, scannerRef, getTimestamp, matStateRef)
    local handlers = {}

    -- OnObjectAdded: object appeared on a square (placed, dropped, spawned).
    -- If on an active square, mark for rescan.
    function handlers.onObjectAdded(obj)
        ProxProfiler.startTimer("EventFilter", getTimestamp)
        if not obj then
            ProxProfiler.stopTimer("EventFilter", getTimestamp)
            return
        end
        local state = stateRef()
        if not state then
            ProxProfiler.stopTimer("EventFilter", getTimestamp)
            return
        end

        local square = obj:getSquare()
        if not square then
            ProxProfiler.stopTimer("EventFilter", getTimestamp)
            return
        end

        local squareKey = ProxKeys.squareKey(square)
        if state.activeSquares[squareKey] then
            ProxCounters.increment(countersRef(), "eventFilterHits")
            ProxCounters.increment(countersRef(), "targetedDirties")
            -- Trigger rescan of current neighborhood
            scannerRef().forceRescan(state, configRef(), countersRef(), getTimestamp)
        else
            ProxCounters.increment(countersRef(), "eventFilterMisses")
        end
        ProxProfiler.stopTimer("EventFilter", getTimestamp)
    end

    -- OnObjectAboutToBeRemoved: object about to leave a square (picked up, destroyed).
    function handlers.onObjectAboutToBeRemoved(obj)
        ProxProfiler.startTimer("EventFilter", getTimestamp)
        if not obj then
            ProxProfiler.stopTimer("EventFilter", getTimestamp)
            return
        end
        local state = stateRef()
        if not state then
            ProxProfiler.stopTimer("EventFilter", getTimestamp)
            return
        end

        local square = obj:getSquare()
        if not square then
            ProxProfiler.stopTimer("EventFilter", getTimestamp)
            return
        end

        local squareKey = ProxKeys.squareKey(square)
        if state.activeSquares[squareKey] then
            ProxCounters.increment(countersRef(), "eventFilterHits")
            ProxCounters.increment(countersRef(), "targetedDirties")
            scannerRef().forceRescan(state, configRef(), countersRef(), getTimestamp)
        else
            ProxCounters.increment(countersRef(), "eventFilterMisses")
        end
        ProxProfiler.stopTimer("EventFilter", getTimestamp)
    end

    -- OnContainerUpdate: Java fires this when container contents change
    -- (item transfers, food rot, clothing wear, etc.). We don't know WHICH
    -- container, but we don't need to — just set a dirty flag so the
    -- materializer runs an O(sources) count check on its next tick instead
    -- of skipping via the epoch shortcut. Cost: one field write.
    --
    -- CRITICAL: also trigger ISInventoryPage.dirtyUI() when the materializer
    -- has a completed build ("ready" phase). Without this, the UI refresh
    -- that actually ticks the materializer won't happen until some unrelated
    -- event fires refreshBackpacks(). Result: ghost items linger in the
    -- virtual tab until the player walks away and back. dirtyUI() is cheap
    -- (sets a boolean; PZ processes at most one refresh per frame).
    function handlers.onContainerUpdate()
        local ms = matStateRef and matStateRef()
        if ms then
            ms.contentDirty = true
            -- Only schedule UI refresh when materializer has a completed build
            -- that might now show stale/ghost items. During active builds
            -- (appending/diffing/clearing) or idle, drift is caught naturally.
            if ms.phase == "ready" then
                if ISInventoryPage and ISInventoryPage.dirtyUI then
                    ISInventoryPage.dirtyUI()
                end
            end
        end
    end

    return handlers
end

return ProxEvents
