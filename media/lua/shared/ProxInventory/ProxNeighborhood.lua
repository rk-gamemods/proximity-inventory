-- ProxNeighborhood: Spatial membership - which squares are in the active neighborhood.
-- Max 9 squares (player + 8 adjacent same-Z). Rebuilt only on square change.

local ProxKeys = require("ProxInventory/ProxKeys")
local ProxConfig = require("ProxInventory/ProxConfig")

local ProxNeighborhood = {}

-- PZ IsoDirections enum values. getAdjacentSquare() takes IsoDirections, NOT ints.
-- Actual PZ ordinals: N=0, NW=1, W=2, SW=3, S=4, SE=5, E=6, NE=7
-- We iterate all 8 so order doesn't matter functionally.
ProxNeighborhood.DIRECTIONS = nil -- populated in init() after IsoDirections global exists

-- Initialize directions from PZ IsoDirections enum. Called during mod init.
function ProxNeighborhood.init()
    ProxNeighborhood.DIRECTIONS = {
        IsoDirections.N,  IsoDirections.NW, IsoDirections.W,  IsoDirections.SW,
        IsoDirections.S,  IsoDirections.SE, IsoDirections.E,  IsoDirections.NE,
    }
end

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

    -- Check 8 adjacent squares (requires init() to have been called)
    local dirs = ProxNeighborhood.DIRECTIONS
    if not dirs then return true end -- graceful fallback if init not called yet
    for _, dir in ipairs(dirs) do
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
