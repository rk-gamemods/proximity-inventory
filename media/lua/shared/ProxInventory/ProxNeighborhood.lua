-- ProxNeighborhood: Spatial membership - which squares are in the active neighborhood.
-- Max 9 squares (player + 8 adjacent same-Z). Rebuilt only on square change.

local ProxKeys = require("ProxInventory/ProxKeys")
local ProxConfig = require("ProxInventory/ProxConfig")

local ProxNeighborhood = {}

-- Direction indices 0-7 map to PZ's getAdjacentSquare(dir)
-- 0=N, 1=NE, 2=E, 3=SE, 4=S, 5=SW, 6=W, 7=NW
ProxNeighborhood.DIRECTIONS = { 0, 1, 2, 3, 4, 5, 6, 7 }
ProxNeighborhood.DIR_NAMES = { "N", "NE", "E", "SE", "S", "SW", "W", "NW" }

-- Build the active neighborhood from the player's current square.
-- Populates state.activeSquares = { squareKey -> { sq=IsoGridSquare, reachable=bool } }
-- Returns: changed (bool) - whether the neighborhood changed from previous
function ProxNeighborhood.buildNeighborhood(playerObj, state, config)
    local playerSquare = playerObj:getCurrentSquare()
    if playerSquare == nil then
        state.activeSquares = {}
        return false
    end

    local newSquares = {}
    local playerKey = ProxKeys.squareKey(playerSquare)

    -- Player square is always included, always reachable
    newSquares[playerKey] = { sq = playerSquare, reachable = true }

    -- Check 8 adjacent squares
    for _, dir in ipairs(ProxNeighborhood.DIRECTIONS) do
        local adj = playerSquare:getAdjacentSquare(dir)
        if adj ~= nil then
            -- Same-Z guard (redundant with canReachTo but explicit)
            if not config.SAME_Z_ONLY or adj:getZ() == playerSquare:getZ() then
                local reachable = playerSquare:canReachTo(adj)
                if reachable then
                    local key = ProxKeys.squareKey(adj)
                    newSquares[key] = { sq = adj, reachable = true }
                end
            end
        end
    end

    state.activeSquares = newSquares
    state.playerSquare = playerSquare
    state.playerSquareKey = playerKey
    return true
end

-- Detect if the player has changed squares since last check.
-- Returns: changed (bool), currentSquare
function ProxNeighborhood.detectSquareChange(playerObj, state)
    local currentSquare = playerObj:getCurrentSquare()
    if currentSquare == nil then
        return false, nil
    end
    if currentSquare ~= state.playerSquare then
        return true, currentSquare
    end
    return false, currentSquare
end

return ProxNeighborhood
