-- ProxEvents: Object-level event listeners for targeted invalidation.
-- Listens to OnObjectAdded/OnObjectAboutToBeRemoved on active squares only.
-- Client-side module.

local ProxKeys = require("ProxInventory/ProxKeys")
local ProxCounters = require("ProxInventory/ProxCounters")

local ProxEvents = {}

-- Called from ProxInit with shared references.
-- Returns event handler functions for registration.
function ProxEvents.createHandlers(stateRef, configRef, countersRef, scannerRef, getTimestamp)
    local handlers = {}

    -- OnObjectAdded: object appeared on a square (placed, dropped, spawned).
    -- If on an active square, mark for rescan.
    function handlers.onObjectAdded(obj)
        if not obj then return end
        local state = stateRef()
        if not state then return end

        local square = obj:getSquare()
        if not square then return end

        local squareKey = ProxKeys.squareKey(square)
        if state.activeSquares[squareKey] then
            ProxCounters.increment(countersRef(), "eventFilterHits")
            ProxCounters.increment(countersRef(), "targetedDirties")
            -- Trigger rescan of current neighborhood
            scannerRef().forceRescan(state, configRef(), countersRef(), getTimestamp)
        else
            ProxCounters.increment(countersRef(), "eventFilterMisses")
        end
    end

    -- OnObjectAboutToBeRemoved: object about to leave a square (picked up, destroyed).
    function handlers.onObjectAboutToBeRemoved(obj)
        if not obj then return end
        local state = stateRef()
        if not state then return end

        local square = obj:getSquare()
        if not square then return end

        local squareKey = ProxKeys.squareKey(square)
        if state.activeSquares[squareKey] then
            ProxCounters.increment(countersRef(), "eventFilterHits")
            ProxCounters.increment(countersRef(), "targetedDirties")
            scannerRef().forceRescan(state, configRef(), countersRef(), getTimestamp)
        else
            ProxCounters.increment(countersRef(), "eventFilterMisses")
        end
    end

    return handlers
end

return ProxEvents
