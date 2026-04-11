-- ProxQuery: Read-path for inventory, crafting, and transfer questions.
-- Consumes data populated by ProxScanner and ProxAggregate.

local ProxState = require("ProxInventory/ProxState")
local ProxAggregate = require("ProxInventory/ProxAggregate")

local ProxQuery = {}

-- Check if any nearby source has at least one of this item type.
-- Ensures aggregate is built if needed. Returns: hasItem (bool), count (int)
function ProxQuery.hasNearbyItem(state, fullType, counters, getTimestamp)
    ProxAggregate.ensure(state, counters, getTimestamp)
    return ProxAggregate.hasItem(state, fullType)
end

-- Get count of a specific item type across all nearby sources.
function ProxQuery.getNearbyItemCount(state, fullType, counters, getTimestamp)
    ProxAggregate.ensure(state, counters, getTimestamp)
    return ProxAggregate.getCount(state, fullType)
end

-- Get total item count across all nearby sources.
function ProxQuery.getTotalNearbyItems(state, counters, getTimestamp)
    ProxAggregate.ensure(state, counters, getTimestamp)
    return state.aggregate.totalItemCount
end

-- Get aggregate summary (for diagnostics/UI).
function ProxQuery.getAggregateSummary(state, counters, getTimestamp)
    ProxAggregate.ensure(state, counters, getTimestamp)
    local agg = state.aggregate
    local uniqueCount = 0
    for _ in pairs(agg.countsByType) do
        uniqueCount = uniqueCount + 1
    end
    return {
        totalItems = agg.totalItemCount,
        totalSources = agg.totalSourceCount,
        uniqueTypes = uniqueCount,
        epoch = agg.aggregateEpoch,
        valid = agg.valid,
    }
end

-- Get all unique item types in the aggregate (for search/filter).
function ProxQuery.getUniqueItemTypes(state, counters, getTimestamp)
    ProxAggregate.ensure(state, counters, getTimestamp)
    local types = {}
    for fullType, _ in pairs(state.aggregate.countsByType) do
        types[#types + 1] = fullType
    end
    table.sort(types)
    return types
end

-- Resolve which concrete source contains a specific item (for transfer).
-- Returns the first source with the item, or nil.
function ProxQuery.resolveTransferSource(state, fullType, counters, getTimestamp)
    ProxAggregate.ensure(state, counters, getTimestamp)
    local sources = ProxState.getLiveSources(state)
    for _, source in pairs(sources) do
        if source.sourceType == "worldItem" then
            if source.ref:getFullType() == fullType then
                return source
            end
        elseif source.ref then
            local items = source.ref:getItems()
            if items then
                for i = 0, items:size() - 1 do
                    local item = items:get(i)
                    if item and item:getFullType() == fullType then
                        return source
                    end
                end
            end
        end
    end
    return nil
end

-- Resolve ALL sources that contain a specific item type (for multi-source stacks).
-- Returns ordered list of { source, count } sorted by count descending.
function ProxQuery.resolveAllTransferSources(state, fullType, counters, getTimestamp)
    ProxAggregate.ensure(state, counters, getTimestamp)
    local sources = ProxState.getLiveSources(state)
    local results = {}
    for _, source in pairs(sources) do
        if source.sourceType == "worldItem" then
            if source.ref:getFullType() == fullType then
                results[#results + 1] = { source = source, count = 1 }
            end
        elseif source.ref then
            local items = source.ref:getItems()
            if items then
                local typeCount = 0
                for i = 0, items:size() - 1 do
                    local item = items:get(i)
                    if item and item:getFullType() == fullType then
                        typeCount = typeCount + 1
                    end
                end
                if typeCount > 0 then
                    results[#results + 1] = { source = source, count = typeCount }
                end
            end
        end
    end
    -- Sort by count descending (drain largest stacks first)
    table.sort(results, function(a, b) return a.count > b.count end)
    return results
end

-- Get flat list of all InventoryItem refs from container/corpse sources.
-- Useful for diagnostics and direct iteration. Skips world items.
function ProxQuery.getAllNearbyItems(state, counters, getTimestamp)
    ProxAggregate.ensure(state, counters, getTimestamp)
    local sources = ProxState.getLiveSources(state)
    local items = {}
    for _, source in pairs(sources) do
        if source.sourceType == "container" or source.sourceType == "corpse" then
            local srcItems = source.ref:getItems()
            if srcItems then
                for i = 0, srcItems:size() - 1 do
                    local item = srcItems:get(i)
                    if item then
                        items[#items + 1] = item
                    end
                end
            end
        end
    end
    return items
end

return ProxQuery
