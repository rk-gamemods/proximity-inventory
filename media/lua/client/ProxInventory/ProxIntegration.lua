-- ProxIntegration: OnRefreshInventoryWindowContainers listener.
-- Injects a single "Nearby Items" tab into the loot panel that shows ALL
-- items from nearby containers and corpses in one unified virtual inventory.
-- Uses the chunked delta materializer for smooth performance at extreme scale.
--
-- Injection strategy: hooks the "begin" event (fires after vanilla pools
-- existing buttons and wipes `backpacks`, but BEFORE it rebuilds the loot
-- panel). The virtual tab is added first, so vanilla naturally places every
-- real container below it. No post-build reordering is needed.
--
-- Pool behavior: PZ reuses button UIElements via a button pool
-- (see addContainerButton / refreshBackpacks). By injecting at "begin",
-- our virtual button is consumed FIRST from the pool and stays first in the
-- rebuilt list. If we skip showing the virtual tab for a cycle, we MUST
-- remove the cached virtual button from the pool or the first real container
-- will inherit it and clicks shift by one.
--
-- This mirrors the Workshop fork's timing choice (inject at "begin") while
-- keeping our zero-monkey-patch approach.
--
-- Visual indicators on the tab button:
--   Border GREEN  → fully loaded, all items materialized
--   Border YELLOW → loading/building inventory (chunked append in progress)
--   Border RED    → inactive (player moving, no scan data)
-- Tooltip shows live status text.

local ProxCounters = require("ProxInventory/ProxCounters")
local ProxMaterializer = require("ProxInventory/ProxMaterializer")
local ProxProfiler = require("ProxInventory/ProxProfiler")

local ProxIntegration = {}
ProxIntegration.virtualContainer = nil
ProxIntegration.materializerState = nil

-- Color constants for border indicator
local COLOR_GREEN  = { r = 0.2, g = 0.8, b = 0.2, a = 0.9 }
local COLOR_YELLOW = { r = 0.9, g = 0.8, b = 0.1, a = 0.9 }
local COLOR_RED    = { r = 0.8, g = 0.2, b = 0.2, a = 0.7 }

-- Called from ProxInit with shared references.
-- containerFactory: optional function() → ItemContainer (for testing)
-- getTimestampFn: function() → ms (timing source; getTimestampMs in production)
-- getFPSFn: optional function() → number (getAverageFPS wrapper; nil in tests)
-- isMovingFn: optional function() → bool (player movement check)
-- Returns the event handler function for registration.
function ProxIntegration.createHandler(stateRef, configRef, countersRef, containerFactory, getTimestampFn, getFPSFn, isMovingFn)
    local syntheticContainer = nil
    local materializerState = ProxMaterializer.newState()
    ProxIntegration.materializerState = materializerState
    local cachedVirtualButton = nil

    local function removeCachedButtonFromPool(inventoryPage)
        if not cachedVirtualButton or not inventoryPage.buttonPool then return end
        for i = #inventoryPage.buttonPool, 1, -1 do
            if inventoryPage.buttonPool[i] == cachedVirtualButton then
                table.remove(inventoryPage.buttonPool, i)
                break
            end
        end
    end

    -- OnRefreshInventoryWindowContainers callback.
    -- Injects on "begin" so the virtual tab is first in the rebuilt list.
    local function onRefreshContainers(inventoryPage, reason)
        if reason ~= "begin" then return end

        ProxProfiler.startTimer("RefreshContainers", getTimestampFn)

        local state = stateRef()
        if not state then
            ProxProfiler.stopTimer("RefreshContainers", getTimestampFn)
            return
        end
        local config = configRef()
        local counters = countersRef()

        ProxCounters.increment(counters, "refreshListenerCalls")

        -- Only inject into the loot panel (not the player inventory panel)
        if inventoryPage.onCharacter then
            ProxProfiler.stopTimer("RefreshContainers", getTimestampFn)
            return
        end

        -- Only inject when scan has completed at least once
        if state.scan.status ~= "ready" and state.scan.lastCompleteEpoch < 0 then
            ProxProfiler.stopTimer("RefreshContainers", getTimestampFn)
            return
        end

        -- Check player movement
        local moving = isMovingFn and isMovingFn() or false

        -- Vanilla transfer paths reliably dirty the inventory UI, but they do
        -- not reliably fire OnContainerUpdate for the source container we
        -- proxy. When the loot window refreshes on the same completed epoch,
        -- treat it as a possible content change and let the materializer do
        -- its cheap O(sources) count-drift check instead of taking the same-
        -- epoch O(1) fast path and leaving ghost items behind.
        if materializerState.phase == "ready"
            and state.scan.lastCompleteEpoch >= 0
            and state.scan.lastCompleteEpoch == materializerState.lastBuiltEpoch then
            materializerState.contentDirty = true
        end

        -- Create synthetic container lazily
        if not syntheticContainer then
            if containerFactory then
                syntheticContainer = containerFactory()
            else
                syntheticContainer = ItemContainer.new()
            end
            ProxIntegration.virtualContainer = syntheticContainer
        end

        -- Tick the materializer (budgeted, chunked, delta-aware)
        local phase, count = ProxMaterializer.tick(
            syntheticContainer, materializerState, state, config, counters,
            getTimestampFn, getFPSFn, moving
        )

        -- Determine label and status color
        local label, borderColor, tooltipText
        if moving then
            label = (config.VIRTUAL_TAB_LABEL or "Nearby") .. " (paused)"
            borderColor = COLOR_RED
            tooltipText = "Inventory paused while moving"
        elseif phase == "appending" or phase == "diffing" or phase == "clearing" then
            label = (config.VIRTUAL_TAB_LABEL or "Nearby") .. " (" .. count .. "...)"
            borderColor = COLOR_YELLOW
            tooltipText = "Loading nearby items... (" .. count .. " so far)"
        elseif count > 0 then
            label = (config.VIRTUAL_TAB_LABEL or "Nearby") .. " (" .. count .. ")"
            borderColor = COLOR_GREEN
            tooltipText = count .. " items from nearby containers"
        else
            -- No items and not loading — skip injection entirely
            ProxProfiler.stopTimer("RefreshContainers", getTimestampFn)
            return
        end

        local backpacks = inventoryPage.backpacks
        if not backpacks then
            ProxProfiler.stopTimer("RefreshContainers", getTimestampFn)
            return
        end

        -- If we are not showing the virtual tab this cycle, strip the cached
        -- button out of the pool so vanilla's first real container doesn't
        -- inherit it and create a one-position click offset.
        if not moving and phase ~= "appending" and phase ~= "diffing" and phase ~= "clearing" and count <= 0 then
            removeCachedButtonFromPool(inventoryPage)
            return
        end

        -- Ensure the cached virtual button, if present, is first in the pool
        -- so addContainerButton reuses it for the first rebuilt slot.
        if cachedVirtualButton and inventoryPage.buttonPool then
            removeCachedButtonFromPool(inventoryPage)
            table.insert(inventoryPage.buttonPool, 1, cachedVirtualButton)
        end

        -- Add button via PZ's addContainerButton while backpacks is empty, so
        -- vanilla naturally places it first and all real containers follow.
        local newButton
        if inventoryPage.addContainerButton then
            newButton = inventoryPage:addContainerButton(syntheticContainer, nil, label, tooltipText)
        else
            newButton = {
                name = label,
                texture = nil,
                container = syntheticContainer,
                inventory = syntheticContainer,
                tooltip = tooltipText,
            }
            backpacks[#backpacks + 1] = newButton
        end
        cachedVirtualButton = newButton

        ProxCounters.increment(counters, "virtualTabInjections")

        -- Apply border color indicator
        if newButton and newButton.setBorderRGBA then
            newButton:setBorderRGBA(borderColor.r, borderColor.g, borderColor.b, borderColor.a)
        end

        ProxProfiler.stopTimer("RefreshContainers", getTimestampFn)
    end

    return onRefreshContainers
end

function ProxIntegration.getVirtualContainer()
    return ProxIntegration.virtualContainer
end

function ProxIntegration.getMaterializerState()
    return ProxIntegration.materializerState
end

return ProxIntegration
