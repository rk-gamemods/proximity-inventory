-- ProxMocks: Mock factories for PZ objects. Enables off-game testing of all shared modules.
-- Each mock replicates the PZ API surface used by ProxInventory modules.

local ProxMocks = {}

---------------------------------------------------------------------------
-- Mock IsoDirections (Java enum exposed globally in PZ)
-- Actual ordinals: N=0, NW=1, W=2, SW=3, S=4, SE=5, E=6, NE=7
---------------------------------------------------------------------------
IsoDirections = {}
IsoDirections.N  = { name = "N",  index = 0 }
IsoDirections.NW = { name = "NW", index = 1 }
IsoDirections.W  = { name = "W",  index = 2 }
IsoDirections.SW = { name = "SW", index = 3 }
IsoDirections.S  = { name = "S",  index = 4 }
IsoDirections.SE = { name = "SE", index = 5 }
IsoDirections.E  = { name = "E",  index = 6 }
IsoDirections.NE = { name = "NE", index = 7 }

-- Convert integer ordinal to IsoDirections value
function IsoDirections.fromIndex(idx)
    local byIndex = {
        [0] = IsoDirections.N,  [1] = IsoDirections.NW, [2] = IsoDirections.W,
        [3] = IsoDirections.SW, [4] = IsoDirections.S,  [5] = IsoDirections.SE,
        [6] = IsoDirections.E,  [7] = IsoDirections.NE,
    }
    return byIndex[idx]
end

-- All 8 directions in ordinal order (for iteration)
IsoDirections._all = {
    IsoDirections.N, IsoDirections.NW, IsoDirections.W, IsoDirections.SW,
    IsoDirections.S, IsoDirections.SE, IsoDirections.E, IsoDirections.NE,
}

---------------------------------------------------------------------------
-- Mock clock (controllable time source)
---------------------------------------------------------------------------
ProxMocks.clock = { time = 0 }

function ProxMocks.clock.getTimestampMs()
    return ProxMocks.clock.time
end

function ProxMocks.clock.advance(ms)
    ProxMocks.clock.time = ProxMocks.clock.time + ms
end

function ProxMocks.clock.reset()
    ProxMocks.clock.time = 0
end

---------------------------------------------------------------------------
-- Mock ArrayList (Java-style indexed list used by PZ)
---------------------------------------------------------------------------
function ProxMocks.createArrayList(items)
    items = items or {}
    local list = {}
    list._items = items
    function list:size() return #self._items end
    function list:get(idx) return self._items[idx + 1] end -- 0-based
    function list:add(item) self._items[#self._items + 1] = item end
    function list:remove(idx) table.remove(self._items, idx + 1) end -- 0-based
    function list:clear()
        for i = #self._items, 1, -1 do self._items[i] = nil end
    end
    function list:contains(item)
        for _, v in ipairs(self._items) do
            if v == item then return true end
        end
        return false
    end
    return list
end

---------------------------------------------------------------------------
-- Mock InventoryItem
---------------------------------------------------------------------------
function ProxMocks.createItem(fullType, name)
    local item = {}
    item._fullType = fullType or "Base.Hammer"
    item._name = name or fullType
    item._container = nil  -- set by createContainer
    function item:getFullType() return self._fullType end
    function item:getName() return self._name end
    function item:getContainer() return self._container end
    return item
end

---------------------------------------------------------------------------
-- Mock ItemContainer
---------------------------------------------------------------------------
function ProxMocks.createContainer(items, containerType)
    local container = {}
    container._items = ProxMocks.createArrayList(items or {})
    container._type = containerType or "crate"
    -- Set container ref on each item (like PZ does)
    for _, item in ipairs(items or {}) do
        if item._container == nil then
            item._container = container
        end
    end
    function container:getItems() return self._items end
    function container:getType() return self._type end
    return container
end

---------------------------------------------------------------------------
-- Mock IsoObject (furniture with containers)
---------------------------------------------------------------------------
function ProxMocks.createIsoObject(containers, square, name)
    local obj = {}
    obj._containers = containers or {}
    obj._square = square
    obj._name = name or "Crate"
    function obj:getContainerCount() return #self._containers end
    function obj:getContainerByIndex(idx) return self._containers[idx + 1] end
    function obj:getContainer() return self._containers[1] end
    function obj:getSquare() return self._square end
    function obj:getName() return self._name end
    return obj
end

---------------------------------------------------------------------------
-- Mock IsoDeadBody (corpse with inventory)
-- isAnimal() reflects PZ Build 42 IsoDeadBody.isAnimal() API (svn-964).
-- Default: false (human/zombie corpse). Set body._isAnimal = true for animal.
---------------------------------------------------------------------------
function ProxMocks.createCorpse(items, square)
    local body = {}
    body._container = ProxMocks.createContainer(items or {}, "corpse_inventory")
    body._square = square
    body._isAnimal = false
    function body:getContainer() return self._container end
    function body:getSquare() return self._square end
    function body:getName() return "Corpse" end
    function body:getContainerCount() return 0 end
    function body:isAnimal() return self._isAnimal end
    return body
end

---------------------------------------------------------------------------
-- Mock IsoWorldInventoryObject (floor item wrapping a single InventoryItem)
---------------------------------------------------------------------------
function ProxMocks.createWorldItem(item, square)
    local wo = {}
    wo._item = item
    wo._square = square
    function wo:getItem() return self._item end
    function wo:getSquare() return self._square end
    function wo:getName() return self._item and self._item:getName() or "item" end
    function wo:getContainerCount() return 0 end
    function wo:getContainer() return nil end
    return wo
end

---------------------------------------------------------------------------
-- Mock IsoGridSquare
---------------------------------------------------------------------------
function ProxMocks.createSquare(x, y, z, opts)
    opts = opts or {}
    local sq = {}
    sq._x = x
    sq._y = y
    sq._z = z
    sq._objects = ProxMocks.createArrayList(opts.objects or {})
    sq._worldObjects = ProxMocks.createArrayList(opts.worldObjects or {})
    sq._staticMovingObjects = ProxMocks.createArrayList(opts.staticMovingObjects or {})
    sq._adjacent = opts.adjacent or {}
    sq._canReachTo = opts.canReachTo or {}

    function sq:getX() return self._x end
    function sq:getY() return self._y end
    function sq:getZ() return self._z end
    function sq:getObjects() return self._objects end
    function sq:getWorldObjects() return self._worldObjects end
    function sq:getStaticMovingObjects() return self._staticMovingObjects end

    function sq:getAdjacentSquare(dir)
        return self._adjacent[dir]
    end

    function sq:canReachTo(other)
        if other == self then return true end
        -- Check lookup table
        for _, entry in ipairs(self._canReachTo) do
            if entry.sq == other then return entry.reachable end
        end
        return true -- default: reachable
    end

    -- Wire back-references: objects on this square point back to it
    for i = 0, sq._objects:size() - 1 do
        local obj = sq._objects:get(i)
        if obj then obj._square = sq end
    end
    for i = 0, sq._worldObjects:size() - 1 do
        local wo = sq._worldObjects:get(i)
        if wo then wo._square = sq end
    end
    for i = 0, sq._staticMovingObjects:size() - 1 do
        local mo = sq._staticMovingObjects:get(i)
        if mo then mo._square = sq end
    end

    return sq
end

---------------------------------------------------------------------------
-- Mock IsoPlayer
---------------------------------------------------------------------------
function ProxMocks.createPlayer(square)
    local player = {}
    player._square = square
    player._moving = false
    function player:getCurrentSquare() return self._square end
    function player:getX() return self._square and self._square:getX() or 0 end
    function player:getY() return self._square and self._square:getY() or 0 end
    function player:getZ() return self._square and self._square:getZ() or 0 end
    function player:isPlayerMoving() return self._moving end
    return player
end

---------------------------------------------------------------------------
-- Scene builder: create a full test scene with connected squares
---------------------------------------------------------------------------
function ProxMocks.createScene(width, height, z)
    z = z or 0
    local squares = {}
    local key = function(x, y) return x .. "_" .. y .. "_" .. z end

    -- Create all squares
    for x = 0, width - 1 do
        for y = 0, height - 1 do
            squares[key(x, y)] = ProxMocks.createSquare(x, y, z)
        end
    end

    -- Wire adjacency using IsoDirections enum keys (matching PZ's actual API)
    -- Direction -> (dx, dy) offsets: N=0,-1  NW=-1,-1  W=-1,0  SW=-1,1  S=0,1  SE=1,1  E=1,0  NE=1,-1
    local dirOffsets = {
        { dir = IsoDirections.N,  dx =  0, dy = -1 },
        { dir = IsoDirections.NW, dx = -1, dy = -1 },
        { dir = IsoDirections.W,  dx = -1, dy =  0 },
        { dir = IsoDirections.SW, dx = -1, dy =  1 },
        { dir = IsoDirections.S,  dx =  0, dy =  1 },
        { dir = IsoDirections.SE, dx =  1, dy =  1 },
        { dir = IsoDirections.E,  dx =  1, dy =  0 },
        { dir = IsoDirections.NE, dx =  1, dy = -1 },
    }

    for x = 0, width - 1 do
        for y = 0, height - 1 do
            local sq = squares[key(x, y)]
            for _, d in ipairs(dirOffsets) do
                local nx = x + d.dx
                local ny = y + d.dy
                local neighbor = squares[key(nx, ny)]
                sq._adjacent[d.dir] = neighbor
            end
        end
    end

    return squares, key
end

---------------------------------------------------------------------------
-- Populate a square with N corpses each having M items
---------------------------------------------------------------------------
function ProxMocks.populateCorpses(square, numCorpses, itemsPerCorpse, itemPrefix)
    itemPrefix = itemPrefix or "Base.Item"
    local corpses = {}
    for c = 1, numCorpses do
        local items = {}
        for i = 1, itemsPerCorpse do
            items[i] = ProxMocks.createItem(itemPrefix .. "_" .. c .. "_" .. i)
        end
        corpses[c] = ProxMocks.createCorpse(items, square)
    end
    square._staticMovingObjects = ProxMocks.createArrayList(corpses)
    return corpses
end

---------------------------------------------------------------------------
-- Populate a square with N containers each having M items
---------------------------------------------------------------------------
function ProxMocks.populateContainers(square, numContainers, itemsPerContainer, itemPrefix)
    itemPrefix = itemPrefix or "Base.Item"
    local objects = {}
    for c = 1, numContainers do
        local items = {}
        for i = 1, itemsPerContainer do
            items[i] = ProxMocks.createItem(itemPrefix .. "_" .. c .. "_" .. i)
        end
        local container = ProxMocks.createContainer(items, "crate")
        local obj = ProxMocks.createIsoObject({ container }, square, "Crate " .. c)
        objects[c] = obj
    end
    square._objects = ProxMocks.createArrayList(objects)
    return objects
end

---------------------------------------------------------------------------
-- Populate a square with N world items
---------------------------------------------------------------------------
function ProxMocks.populateWorldItems(square, numItems, itemPrefix)
    itemPrefix = itemPrefix or "Base.FloorItem"
    local worldObjects = {}
    for i = 1, numItems do
        local item = ProxMocks.createItem(itemPrefix .. "_" .. i)
        worldObjects[i] = ProxMocks.createWorldItem(item, square)
    end
    square._worldObjects = ProxMocks.createArrayList(worldObjects)
    return worldObjects
end

return ProxMocks
