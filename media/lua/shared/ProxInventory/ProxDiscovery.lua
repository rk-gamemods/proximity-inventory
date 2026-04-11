-- ProxDiscovery: Per-square object enumeration, resumable at object granularity.
-- Writes into ScanState pending buffers. Does NOT build aggregates or inject UI.

local ProxKeys = require("ProxInventory/ProxKeys")
local ProxState = require("ProxInventory/ProxState")
local ProxProfiler = require("ProxInventory/ProxProfiler")

local ProxDiscovery = {}

-- Discover objects on a square with budget awareness.
-- Resumable: picks up from scan.objectPhase / scan.objectIdx on re-entry.
-- Returns: done (bool), objectsProcessed (number)
function ProxDiscovery.discoverSquare(square, squareKey, scan, config, getTimestamp)
    local sqState = scan.pendingSquareStates[squareKey]
    if not sqState then
        sqState = ProxState.newSquareState(squareKey, square)
        scan.pendingSquareStates[squareKey] = sqState
    end

    local objCount = 0
    local budgetCheck = config.OBJECTS_PER_BUDGET_CHECK or 50

    -- Phase 1: World items (IsoWorldInventoryObject)
    if scan.objectPhase == "worldItems" then
        ProxProfiler.startTimer("Discovery:WorldItems", getTimestamp)
        if config.INCLUDE_WORLD_ITEMS then
            local worldItems = square:getWorldObjects()
            if worldItems then
                local count = worldItems:size()
                while scan.objectIdx < count do
                    local wo = worldItems:get(scan.objectIdx)
                    if wo then
                        local item = wo:getItem()
                        if item then
                            local sk = ProxKeys.sourceKey(squareKey, "worldItem", scan.objectIdx, 0)
                            sqState.worldItems[#sqState.worldItems + 1] = { obj = wo, item = item }
                            local source = ProxState.newSourceState(sk, "worldItem", squareKey, item, wo)
                            source.lastKnownItemCount = 1
                            source.lastScannedEpoch = scan.scanEpoch
                            source.category = "worldItem"
                            source.displayName = item.getName and item:getName() or nil
                            scan.pendingSources[sk] = source
                        end
                    end
                    scan.objectIdx = scan.objectIdx + 1
                    objCount = objCount + 1
                    if objCount % budgetCheck == 0 and getTimestamp then
                        if (getTimestamp() - scan.tickStartMs) >= scan.budgetMs then
                            ProxProfiler.stopTimer("Discovery:WorldItems", getTimestamp)
                            return false, objCount
                        end
                    end
                end
            end
        end
        ProxProfiler.stopTimer("Discovery:WorldItems", getTimestamp)
        scan.objectPhase = "corpses"
        scan.objectIdx = 0
    end

    -- Phase 2: Corpses (IsoDeadBody via getStaticMovingObjects)
    if scan.objectPhase == "corpses" then
        ProxProfiler.startTimer("Discovery:Corpses", getTimestamp)
        if config.INCLUDE_CORPSE_CONTAINERS then
            local movingObjects = square:getStaticMovingObjects()
            if movingObjects then
                local count = movingObjects:size()
                while scan.objectIdx < count do
                    local mo = movingObjects:get(scan.objectIdx)
                    if mo then
                        local container = mo:getContainer()
                        if container then
                            local sk = ProxKeys.sourceKey(squareKey, "corpse", scan.objectIdx, 0)
                            sqState.corpses[#sqState.corpses + 1] = { obj = mo, container = container }
                            local source = ProxState.newSourceState(sk, "corpse", squareKey, container, mo)
                            local items = container:getItems()
                            source.lastKnownItemCount = items and items:size() or 0
                            source.lastScannedEpoch = scan.scanEpoch
                            source.category = "corpse"
                            source.displayName = mo.getName and mo:getName() or nil
                            scan.pendingSources[sk] = source
                        end
                    end
                    scan.objectIdx = scan.objectIdx + 1
                    objCount = objCount + 1
                    if objCount % budgetCheck == 0 and getTimestamp then
                        if (getTimestamp() - scan.tickStartMs) >= scan.budgetMs then
                            ProxProfiler.stopTimer("Discovery:Corpses", getTimestamp)
                            return false, objCount
                        end
                    end
                end
            end
        end
        ProxProfiler.stopTimer("Discovery:Corpses", getTimestamp)
        scan.objectPhase = "containers"
        scan.objectIdx = 0
    end

    -- Phase 3: Furniture containers (IsoObject with getContainerCount > 0)
    if scan.objectPhase == "containers" then
        ProxProfiler.startTimer("Discovery:Containers", getTimestamp)
        if config.INCLUDE_FURNITURE_CONTAINERS then
            local objects = square:getObjects()
            if objects then
                local count = objects:size()
                while scan.objectIdx < count do
                    local obj = objects:get(scan.objectIdx)
                    if obj then
                        local containerCount = obj:getContainerCount()
                        if containerCount and containerCount > 0 then
                            for c = 0, containerCount - 1 do
                                local container = obj:getContainerByIndex(c)
                                if container then
                                    local sk = ProxKeys.sourceKey(squareKey, "container", scan.objectIdx, c)
                                    sqState.containers[#sqState.containers + 1] = {
                                        obj = obj,
                                        container = container,
                                        containerIdx = c,
                                    }
                                    local source = ProxState.newSourceState(sk, "container", squareKey, container, obj)
                                    local items = container:getItems()
                                    source.lastKnownItemCount = items and items:size() or 0
                                    source.lastScannedEpoch = scan.scanEpoch
                                    source.category = "furniture"
                                    local cType = container.getType and container:getType() or nil
                                    local oName = obj.getName and obj:getName() or nil
                                    source.displayName = cType or oName
                                    scan.pendingSources[sk] = source
                                end
                            end
                        end
                    end
                    scan.objectIdx = scan.objectIdx + 1
                    objCount = objCount + 1
                    if objCount % budgetCheck == 0 and getTimestamp then
                        if (getTimestamp() - scan.tickStartMs) >= scan.budgetMs then
                            ProxProfiler.stopTimer("Discovery:Containers", getTimestamp)
                            return false, objCount
                        end
                    end
                end
            end
        end
        ProxProfiler.stopTimer("Discovery:Containers", getTimestamp)
        scan.objectPhase = "done"
    end

    return true, objCount
end

return ProxDiscovery
