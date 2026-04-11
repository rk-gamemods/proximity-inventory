-- ProxAggregate: Lazy aggregate item counts for O(1) availability lookups.
-- Built on first query after invalidation. Budget-aware for extreme density.

local ProxState = require("ProxInventory/ProxState")
local ProxCounters = require("ProxInventory/ProxCounters")
local ProxProfiler = require("ProxInventory/ProxProfiler")

local ProxAggregate = {}

-- Build aggregate counts from current live sources.
-- For normal density (<5K items) completes in one call.
-- For extreme density, caller should wrap in budget check.
-- Returns: built (bool)
function ProxAggregate.build(state, counters, getTimestamp)
    ProxProfiler.startTimer("AggregateBuild", getTimestamp)
    local sources = ProxState.getLiveSources(state)
    local aggregate = state.aggregate

    local startMs = getTimestamp and getTimestamp() or 0
    local counts = {}
    local totalItems = 0
    local totalSources = 0
    local sourceKeys = {}

    for sourceKey, source in pairs(sources) do
        totalSources = totalSources + 1
        sourceKeys[#sourceKeys + 1] = sourceKey

        if source.sourceType == "worldItem" then
            -- Single item, ref is InventoryItem
            local fullType = source.ref:getFullType()
            counts[fullType] = (counts[fullType] or 0) + 1
            totalItems = totalItems + 1
        else
            -- Container-based source (furniture or corpse), ref is ItemContainer
            local items = source.ref:getItems()
            if items then
                local itemCount = items:size()
                for i = 0, itemCount - 1 do
                    local item = items:get(i)
                    if item then
                        local fullType = item:getFullType()
                        counts[fullType] = (counts[fullType] or 0) + 1
                        totalItems = totalItems + 1
                    end
                end
            end
        end
    end

    aggregate.countsByType = counts
    aggregate.totalItemCount = totalItems
    aggregate.totalSourceCount = totalSources
    aggregate.sourceKeys = sourceKeys
    aggregate.aggregateEpoch = state.epoch
    aggregate.buildReason = "query"
    aggregate.builtAtMs = startMs
    aggregate.buildDurationMs = getTimestamp and (getTimestamp() - startMs) or 0
    aggregate.valid = true

    ProxCounters.increment(counters, "aggregateBuilds")
    ProxCounters.updateWorst(counters, "worstItemCountObserved", totalItems)
    ProxProfiler.stopTimer("AggregateBuild", getTimestamp)

    return true
end

-- Invalidate aggregate (called when scan completes or sources change).
function ProxAggregate.invalidate(state)
    state.aggregate.valid = false
end

-- Ensure aggregate is valid, building if needed.
function ProxAggregate.ensure(state, counters, getTimestamp)
    if state.aggregate.valid then
        ProxCounters.increment(counters, "aggregateCacheHits")
        return true
    end
    ProxCounters.increment(counters, "aggregateCacheMisses")
    return ProxAggregate.build(state, counters, getTimestamp)
end

-- O(1) item type lookup after aggregate is built.
function ProxAggregate.getCount(state, fullType)
    if not state.aggregate.valid then return 0 end
    return state.aggregate.countsByType[fullType] or 0
end

-- Check if any nearby source has at least one of this item type.
function ProxAggregate.hasItem(state, fullType)
    if not state.aggregate.valid then return false, 0 end
    local count = state.aggregate.countsByType[fullType] or 0
    return count > 0, count
end

return ProxAggregate
