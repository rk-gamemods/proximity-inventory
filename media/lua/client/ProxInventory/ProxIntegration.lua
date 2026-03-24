-- ProxIntegration: OnRefreshInventoryWindowContainers listener.
-- Injects discovered nearby containers as individual backpack buttons.
-- Zero monkey-patches. Crafting works automatically via vanilla backpack query path.

local ProxState = require("ProxInventory/ProxState")
local ProxQuery = require("ProxInventory/ProxQuery")
local ProxCounters = require("ProxInventory/ProxCounters")

local ProxIntegration = {}

-- Called from ProxInit with shared references.
-- Returns the event handler function for registration.
function ProxIntegration.createHandler(stateRef, configRef, countersRef)
    -- OnRefreshInventoryWindowContainers callback.
    -- inventoryPage: ISInventoryPage instance
    -- reason: "begin" | "beforeFloor" | "buttonsAdded" | "end"
    local function onRefreshContainers(inventoryPage, reason)
        if reason ~= "buttonsAdded" then return end

        local state = stateRef()
        if not state then return end
        local counters = countersRef()

        ProxCounters.increment(counters, "refreshListenerCalls")

        -- Only inject into the loot panel (not the player inventory panel)
        if inventoryPage.onCharacter then return end

        -- Only inject when scan is complete and epoch matches
        local scan = state.scan
        if scan.status ~= "ready" then return end

        -- Get stable list of nearby source containers
        local sourceContainers = ProxQuery.getSourceContainers(state)
        if #sourceContainers == 0 then return end

        -- Inject each nearby container as a backpack button.
        -- Vanilla pattern: inventoryPage.backpacks[n] = { name, texture, container }
        -- We append to the existing backpacks list.
        local backpacks = inventoryPage.backpacks
        if not backpacks then return end

        local injected = 0
        for _, entry in ipairs(sourceContainers) do
            local container = entry.container
            if container then
                -- Build button definition matching vanilla format.
                -- Vanilla backpack entries are tables with: name, texture, container
                local containerName = nil
                if entry.objRef and entry.objRef.getName then
                    containerName = entry.objRef:getName()
                end
                if not containerName or containerName == "" then
                    if entry.sourceType == "corpse" then
                        containerName = "Corpse"
                    else
                        containerName = container:getType() or "Container"
                    end
                end

                -- Use vanilla addContainerButton if available, fallback to direct table insert.
                -- Decision: Use addContainerButton as it handles texture and internal state.
                if inventoryPage.addContainerButton then
                    inventoryPage:addContainerButton(container, nil, containerName)
                else
                    -- Fallback: direct append to backpacks table
                    backpacks[#backpacks + 1] = {
                        name = containerName,
                        texture = nil,
                        container = container,
                    }
                end
                injected = injected + 1
            end
        end

        if injected > 0 then
            ProxCounters.increment(counters, "buttonInjections", injected)
        end
    end

    return onRefreshContainers
end

return ProxIntegration
