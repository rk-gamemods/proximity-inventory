-- ProxQuery: Read-path for inventory, crafting, and transfer questions.
-- Consumes Phase 01 data populated by Phase 03 scanner and Phase 05 aggregation.

local ProxState = require("ProxInventory/ProxState")
local ProxAggregate = require("ProxInventory/ProxAggregate")

local ProxQuery = {}

-- Get all discovered source containers (for UI injection).
-- Returns list of { sourceKey, sourceType, container, objRef, squareKey }
-- Skips worldItems (not containers). Stale-while-building safe.
function ProxQuery.getSourceContainers(state)
    local sources = ProxState.getLiveSources(state)
    local result = {}
    for sourceKey, source in pairs(sources) do
        if source.sourceType == "container" or source.sourceType == "corpse" then
            result[#result + 1] = {
                sourceKey = sourceKey,
                sourceType = source.sourceType,
                container = source.ref,
                objRef = source.objRef,
                squareKey = source.squareKey,
            }
        end
    end
    -- Deterministic order: sort by sourceKey for stable UI
    table.sort(result, function(a, b) return a.sourceKey < b.sourceKey end)
    return result
end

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
    return {
        totalItems = agg.totalItemCount,
        totalSources = agg.totalSourceCount,
        uniqueTypes = 0, -- computed below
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

return ProxQuery
