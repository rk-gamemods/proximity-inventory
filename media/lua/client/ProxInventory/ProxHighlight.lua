-- ProxHighlight: Apply vanilla-style world object highlighting for all nearby
-- source containers when the virtual Nearby tab is selected.

local ProxState = require("ProxInventory/ProxState")

local ProxHighlight = {
    highlightedObjects = {},
}

local function canHighlight(obj)
    if not obj then return false end
    if instanceof and instanceof(obj, "IsoPlayer") and not instanceof(obj, "IsoDeadBody") then
        return false
    end
    return obj.setHighlighted ~= nil
end

local function setObjectHighlight(playerNum, obj, enabled)
    if not canHighlight(obj) then return end

    if ISInventoryPage and ISInventoryPage.OnObjectHighlighted then
        ISInventoryPage.OnObjectHighlighted(playerNum, obj, enabled)
    end

    obj:setHighlighted(playerNum, enabled, false)
    if enabled then
        local color = getCore():getObjectHighlitedColor()
        obj:setHighlightColor(playerNum, color)
        if getCore():getOptionDoContainerOutline() then
            obj:setOutlineHighlight(playerNum, true)
            obj:setOutlineHlAttached(playerNum, true)
            obj:setOutlineHighlightCol(playerNum, color:getR(), color:getG(), color:getB(), 1)
        else
            obj:setOutlineHighlight(playerNum, false)
            obj:setOutlineHlAttached(playerNum, false)
        end
    else
        obj:setOutlineHighlight(playerNum, false)
        obj:setOutlineHlAttached(playerNum, false)
    end
end

local function getWantedObjects(state)
    local wanted = {}
    local liveSources = ProxState.getLiveSources(state)
    for _, source in pairs(liveSources) do
        if source.sourceType == "container" or source.sourceType == "corpse" then
            local obj = source.objRef
            if obj ~= nil then
                wanted[obj] = true
            end
        end
    end
    return wanted
end

function ProxHighlight.clear(playerNum)
    for obj, _ in pairs(ProxHighlight.highlightedObjects) do
        setObjectHighlight(playerNum, obj, false)
    end
    ProxHighlight.highlightedObjects = {}
end

function ProxHighlight.update(state, virtualInventory, playerNum, enabled)
    playerNum = playerNum or 0

    if not enabled or not state or not virtualInventory then
        ProxHighlight.clear(playerNum)
        return
    end

    if not getPlayerLoot then
        ProxHighlight.clear(playerNum)
        return
    end

    local lootPage = getPlayerLoot(playerNum)
    if not lootPage or lootPage.isCollapsed then
        ProxHighlight.clear(playerNum)
        return
    end

    if lootPage.inventory ~= virtualInventory then
        ProxHighlight.clear(playerNum)
        return
    end

    local wanted = getWantedObjects(state)

    for obj, _ in pairs(ProxHighlight.highlightedObjects) do
        if not wanted[obj] then
            setObjectHighlight(playerNum, obj, false)
            ProxHighlight.highlightedObjects[obj] = nil
        end
    end

    for obj, _ in pairs(wanted) do
        if not ProxHighlight.highlightedObjects[obj] then
            setObjectHighlight(playerNum, obj, true)
            ProxHighlight.highlightedObjects[obj] = true
        end
    end
end

return ProxHighlight
