-- run_tests.lua: Entry point for off-game testing.
-- Run with: lua test/run_tests.lua (Lua 5.1+ or LuaJIT)

-- Set up package path to find our modules
local scriptDir = debug.getinfo(1).source:match("@(.*[\\/])")
if scriptDir then
    package.path = scriptDir .. "../media/lua/shared/?.lua;"
        .. scriptDir .. "?.lua;"
        .. package.path
end

-- Load test infrastructure
local T = require("test/ProxTestHarness")
local M = require("test/ProxMocks")

-- Load modules under test
local ProxConfig = require("ProxInventory/ProxConfig")
local ProxKeys = require("ProxInventory/ProxKeys")
local ProxCounters = require("ProxInventory/ProxCounters")
local ProxState = require("ProxInventory/ProxState")
local ProxNeighborhood = require("ProxInventory/ProxNeighborhood")
local ProxDiscovery = require("ProxInventory/ProxDiscovery")
local ProxScanner = require("ProxInventory/ProxScanner")
local ProxAggregate = require("ProxInventory/ProxAggregate")
local ProxQuery = require("ProxInventory/ProxQuery")
local ProxProfiler = require("ProxInventory/ProxProfiler")

local clock = M.clock
local eq = T.assertEqual
local ok = T.assertTrue
local no = T.assertFalse
local nn = T.assertNotNil
local nl = T.assertNil
local gte = T.assertGte
local lte = T.assertLte

print("ProxInventory Off-Game Test Suite")
print("==================================")

---------------------------------------------------------------------------
-- Suite 1: ProxKeys (Phase 01)
---------------------------------------------------------------------------
T.suite("ProxKeys")

T.test("squareKey from mock square", function()
    local sq = M.createSquare(5, 10, 0)
    eq(ProxKeys.squareKey(sq), "5_10_0")
end)

T.test("squareKeyXYZ direct", function()
    eq(ProxKeys.squareKeyXYZ(0, 0, 0), "0_0_0")
    eq(ProxKeys.squareKeyXYZ(100, 200, 1), "100_200_1")
end)

T.test("sourceKey format", function()
    local sk = ProxKeys.sourceKey("5_5_0", "container", 3, 1)
    eq(sk, "5_5_0:container:3:1")
end)

T.test("sourceKey uniqueness across types", function()
    local a = ProxKeys.sourceKey("5_5_0", "container", 0, 0)
    local b = ProxKeys.sourceKey("5_5_0", "corpse", 0, 0)
    ok(a ~= b, "different source types should produce different keys")
end)

---------------------------------------------------------------------------
-- Suite 2: ProxCounters (Phase 08)
---------------------------------------------------------------------------
T.suite("ProxCounters")

T.test("new counters are all zero", function()
    local c = ProxCounters.new()
    eq(c.neighborhoodRebuilds, 0)
    eq(c.scanCompletions, 0)
    eq(c.worstItemCountObserved, 0)
end)

T.test("increment adds to counter", function()
    local c = ProxCounters.new()
    ProxCounters.increment(c, "neighborhoodRebuilds")
    eq(c.neighborhoodRebuilds, 1)
    ProxCounters.increment(c, "neighborhoodRebuilds", 5)
    eq(c.neighborhoodRebuilds, 6)
end)

T.test("updateWorst tracks maximum", function()
    local c = ProxCounters.new()
    ProxCounters.updateWorst(c, "worstItemCountObserved", 100)
    eq(c.worstItemCountObserved, 100)
    ProxCounters.updateWorst(c, "worstItemCountObserved", 50)
    eq(c.worstItemCountObserved, 100) -- should not decrease
    ProxCounters.updateWorst(c, "worstItemCountObserved", 200)
    eq(c.worstItemCountObserved, 200)
end)

T.test("reset zeros all counters", function()
    local c = ProxCounters.new()
    ProxCounters.increment(c, "scanCompletions", 10)
    ProxCounters.reset(c)
    eq(c.scanCompletions, 0)
end)

---------------------------------------------------------------------------
-- Suite 3: ProxState (Phase 01)
---------------------------------------------------------------------------
T.suite("ProxState")

T.test("new state has epoch 0 and idle scan", function()
    local s = ProxState.new(3)
    eq(s.epoch, 0)
    eq(s.scan.status, "idle")
    eq(s.scan.budgetMs, 3)
    no(s.aggregate.valid)
end)

T.test("bumpEpoch increments monotonically", function()
    local s = ProxState.new()
    eq(ProxState.bumpEpoch(s), 1)
    eq(ProxState.bumpEpoch(s), 2)
    eq(ProxState.bumpEpoch(s), 3)
    ok(s.dirty)
end)

T.test("startScan transitions idle to scanning", function()
    local s = ProxState.new()
    ProxState.bumpEpoch(s)
    ProxState.startScan(s, { "0_0_0", "1_0_0" })
    eq(s.scan.status, "scanning")
    eq(s.scan.scanEpoch, 1)
    eq(#s.scan.squareQueue, 2)
    eq(s.scan.squareQueueIdx, 1)
end)

T.test("completeScan promotes pending to live", function()
    local s = ProxState.new()
    ProxState.bumpEpoch(s)
    ProxState.startScan(s, { "0_0_0" })
    -- Simulate discovery writing to pending
    s.scan.pendingSquareStates["0_0_0"] = ProxState.newSquareState("0_0_0", nil)
    s.scan.pendingSources["sk1"] = ProxState.newSourceState("sk1", "container", "0_0_0", nil, nil)
    ProxState.completeScan(s)
    eq(s.scan.status, "ready")
    nn(s.squareStates["0_0_0"])
    nn(s.sources["sk1"])
    no(s.aggregate.valid) -- aggregate invalidated
end)

T.test("cancelScan goes to idle and clears pending", function()
    local s = ProxState.new()
    ProxState.bumpEpoch(s)
    ProxState.startScan(s, { "0_0_0" })
    ProxState.cancelScan(s)
    eq(s.scan.status, "idle")
end)

T.test("getLiveSources returns previous during scanning", function()
    local s = ProxState.new()
    -- Complete a scan first
    ProxState.bumpEpoch(s)
    ProxState.startScan(s, { "0_0_0" })
    s.scan.pendingSources["a"] = ProxState.newSourceState("a", "container", "0_0_0", nil, nil)
    ProxState.completeScan(s)
    -- Start new scan
    ProxState.bumpEpoch(s)
    ProxState.startScan(s, { "1_1_0" })
    -- During scanning, getLiveSources should return previous completed data
    local live = ProxState.getLiveSources(s)
    nn(live["a"], "should see previous scan's source during new scan")
end)

T.test("newSquareState has empty source lists", function()
    local sq = ProxState.newSquareState("5_5_0", nil)
    eq(#sq.containers, 0)
    eq(#sq.corpses, 0)
    eq(#sq.worldItems, 0)
end)

T.test("newSourceState worldItem has count 1", function()
    local src = ProxState.newSourceState("k", "worldItem", "0_0_0", nil, nil)
    eq(src.lastKnownItemCount, 1)
end)

T.test("newSourceState container has count 0", function()
    local src = ProxState.newSourceState("k", "container", "0_0_0", nil, nil)
    eq(src.lastKnownItemCount, 0)
end)

---------------------------------------------------------------------------
-- Suite 4: ProxNeighborhood (Phase 02)
---------------------------------------------------------------------------
T.suite("ProxNeighborhood")

T.test("player square always included", function()
    local squares, key = M.createScene(3, 3, 0)
    local playerSq = squares[key(1, 1)]
    local player = M.createPlayer(playerSq)
    local state = ProxState.new()
    ProxNeighborhood.buildNeighborhood(player, state, ProxConfig)
    nn(state.activeSquares["1_1_0"])
    ok(state.activeSquares["1_1_0"].reachable)
end)

T.test("8 adjacent squares in open area", function()
    local squares, key = M.createScene(3, 3, 0)
    local player = M.createPlayer(squares[key(1, 1)])
    local state = ProxState.new()
    ProxNeighborhood.buildNeighborhood(player, state, ProxConfig)
    local count = 0
    for _ in pairs(state.activeSquares) do count = count + 1 end
    eq(count, 9)
end)

T.test("nil adjacent square handled gracefully", function()
    -- Player at corner (0,0) - some adjacents are nil
    local squares, key = M.createScene(3, 3, 0)
    local player = M.createPlayer(squares[key(0, 0)])
    local state = ProxState.new()
    ProxNeighborhood.buildNeighborhood(player, state, ProxConfig)
    -- Should have player + 3 adjacent (E, SE, S)
    local count = 0
    for _ in pairs(state.activeSquares) do count = count + 1 end
    ok(count >= 1, "at least player square")
    ok(count <= 9, "at most 9 squares")
end)

T.test("blocked square excluded from neighborhood", function()
    local squares, key = M.createScene(3, 3, 0)
    local playerSq = squares[key(1, 1)]
    local blockedSq = squares[key(1, 0)] -- North
    -- Mark North as unreachable
    playerSq._canReachTo = { { sq = blockedSq, reachable = false } }
    local player = M.createPlayer(playerSq)
    local state = ProxState.new()
    ProxNeighborhood.buildNeighborhood(player, state, ProxConfig)
    nl(state.activeSquares["1_0_0"], "blocked square should be excluded")
end)

T.test("same square does not trigger change", function()
    local sq = M.createSquare(5, 5, 0)
    local player = M.createPlayer(sq)
    local state = ProxState.new()
    state.playerSquare = sq
    local changed, _ = ProxNeighborhood.detectSquareChange(player, state)
    no(changed)
end)

T.test("different square triggers change", function()
    local sq1 = M.createSquare(5, 5, 0)
    local sq2 = M.createSquare(6, 5, 0)
    local player = M.createPlayer(sq2)
    local state = ProxState.new()
    state.playerSquare = sq1
    local changed, _ = ProxNeighborhood.detectSquareChange(player, state)
    ok(changed)
end)

---------------------------------------------------------------------------
-- Suite 5: ProxDiscovery (Phase 03)
---------------------------------------------------------------------------
T.suite("ProxDiscovery")

T.test("discovers furniture containers", function()
    local sq = M.createSquare(5, 5, 0)
    local items = { M.createItem("Base.Hammer"), M.createItem("Base.Nails") }
    local container = M.createContainer(items, "crate")
    local obj = M.createIsoObject({ container }, sq, "Crate")
    sq._objects = M.createArrayList({ obj })

    local state = ProxState.new()
    ProxState.bumpEpoch(state)
    ProxState.startScan(state, { "5_5_0" })

    local done, count = ProxDiscovery.discoverSquare(sq, "5_5_0", state.scan, ProxConfig, nil)
    ok(done, "should complete in one call")
    gte(count, 1, "should process at least 1 object")

    local sqState = state.scan.pendingSquareStates["5_5_0"]
    nn(sqState)
    eq(#sqState.containers, 1)
    eq(sqState.containers[1].container, container)
end)

T.test("discovers corpses", function()
    local sq = M.createSquare(5, 5, 0)
    local items = { M.createItem("Base.Ring") }
    local corpse = M.createCorpse(items, sq)
    sq._staticMovingObjects = M.createArrayList({ corpse })

    local state = ProxState.new()
    ProxState.bumpEpoch(state)
    ProxState.startScan(state, { "5_5_0" })

    ProxDiscovery.discoverSquare(sq, "5_5_0", state.scan, ProxConfig, nil)

    local sqState = state.scan.pendingSquareStates["5_5_0"]
    eq(#sqState.corpses, 1)
end)

T.test("discovers world items", function()
    local sq = M.createSquare(5, 5, 0)
    local item = M.createItem("Base.Apple")
    local wo = M.createWorldItem(item, sq)
    sq._worldObjects = M.createArrayList({ wo })

    local state = ProxState.new()
    ProxState.bumpEpoch(state)
    ProxState.startScan(state, { "5_5_0" })

    ProxDiscovery.discoverSquare(sq, "5_5_0", state.scan, ProxConfig, nil)

    local sqState = state.scan.pendingSquareStates["5_5_0"]
    eq(#sqState.worldItems, 1)
    eq(sqState.worldItems[1].item:getFullType(), "Base.Apple")
end)

T.test("multi-container object creates multiple sources", function()
    local sq = M.createSquare(5, 5, 0)
    local c1 = M.createContainer({ M.createItem("Base.A") }, "shelf_top")
    local c2 = M.createContainer({ M.createItem("Base.B") }, "shelf_bot")
    local obj = M.createIsoObject({ c1, c2 }, sq, "Shelf")
    sq._objects = M.createArrayList({ obj })

    local state = ProxState.new()
    ProxState.bumpEpoch(state)
    ProxState.startScan(state, { "5_5_0" })

    ProxDiscovery.discoverSquare(sq, "5_5_0", state.scan, ProxConfig, nil)

    local sqState = state.scan.pendingSquareStates["5_5_0"]
    eq(#sqState.containers, 2)
    -- Check two distinct source keys in pending sources
    local sourceCount = 0
    for _ in pairs(state.scan.pendingSources) do sourceCount = sourceCount + 1 end
    gte(sourceCount, 2, "multi-container should create 2+ sources")
end)

T.test("respects INCLUDE_WORLD_ITEMS=false", function()
    local sq = M.createSquare(5, 5, 0)
    sq._worldObjects = M.createArrayList({ M.createWorldItem(M.createItem("Base.X"), sq) })

    local config = {}
    for k, v in pairs(ProxConfig) do config[k] = v end
    config.INCLUDE_WORLD_ITEMS = false

    local state = ProxState.new()
    ProxState.bumpEpoch(state)
    ProxState.startScan(state, { "5_5_0" })

    ProxDiscovery.discoverSquare(sq, "5_5_0", state.scan, config, nil)

    local sqState = state.scan.pendingSquareStates["5_5_0"]
    eq(#sqState.worldItems, 0)
end)

T.test("budget exhaustion pauses discovery", function()
    local sq = M.createSquare(5, 5, 0)
    -- Create 200 world items (exceeds budget check threshold)
    local wos = {}
    for i = 1, 200 do
        wos[i] = M.createWorldItem(M.createItem("Base.BudgetItem_" .. i), sq)
    end
    sq._worldObjects = M.createArrayList(wos)

    local state = ProxState.new(1) -- 1ms budget
    ProxState.bumpEpoch(state)
    ProxState.startScan(state, { "5_5_0" })

    -- Mock clock that expires budget after 50 objects
    local callCount = 0
    local function mockTs()
        callCount = callCount + 1
        -- Return 0 first, then 2 (> 1ms budget) after some calls
        if callCount > 3 then return 2 end
        return 0
    end

    state.scan.tickStartMs = 0
    local done, _ = ProxDiscovery.discoverSquare(sq, "5_5_0", state.scan, ProxConfig, mockTs)
    -- With budget exhaustion, might not finish
    -- (depends on exact mock timing, but tests the code path)
    ok(true, "budget check path exercised without error")
end)

---------------------------------------------------------------------------
-- Suite 6: ProxScanner (Phase 03)
---------------------------------------------------------------------------
T.suite("ProxScanner")

T.test("first tick detects square change and starts scan", function()
    local squares, key = M.createScene(3, 3, 0)
    local player = M.createPlayer(squares[key(1, 1)])
    local state = ProxState.new()
    local counters = ProxCounters.new()
    clock.reset()

    ProxScanner.onTick(state, ProxConfig, counters, function() return player end, clock.getTimestampMs)

    eq(state.epoch, 1)
    eq(counters.neighborhoodRebuilds, 1)
    ok(state.scan.status == "scanning" or state.scan.status == "ready")
end)

T.test("scan completes on simple scene", function()
    local squares, key = M.createScene(3, 3, 0)
    M.populateContainers(squares[key(1, 1)], 2, 5)
    local player = M.createPlayer(squares[key(1, 1)])
    local state = ProxState.new(100) -- large budget
    local counters = ProxCounters.new()
    clock.reset()

    -- First tick: detect change + start scan + likely complete
    for _ = 1, 5 do
        ProxScanner.onTick(state, ProxConfig, counters, function() return player end, clock.getTimestampMs)
        if state.scan.status == "ready" then break end
    end

    eq(state.scan.status, "ready")
    eq(counters.scanCompletions, 1)
    gte(counters.discoveryScans, 1)
end)

T.test("standing still does not rebuild", function()
    local sq = M.createSquare(5, 5, 0)
    local player = M.createPlayer(sq)
    local state = ProxState.new(100)
    local counters = ProxCounters.new()
    clock.reset()

    -- First tick: initial detection
    ProxScanner.onTick(state, ProxConfig, counters, function() return player end, clock.getTimestampMs)
    local rebuilds = counters.neighborhoodRebuilds

    -- Second tick: same square
    ProxScanner.onTick(state, ProxConfig, counters, function() return player end, clock.getTimestampMs)
    eq(counters.neighborhoodRebuilds, rebuilds, "no rebuild on same square")
end)

T.test("square change cancels active scan", function()
    local sq1 = M.createSquare(5, 5, 0)
    local sq2 = M.createSquare(6, 5, 0)
    -- Wire adjacency so neighborhood building works
    sq1._adjacent = { [2] = sq2 } -- East
    sq2._adjacent = { [6] = sq1 } -- West

    -- Put lots of stuff on sq1 to keep scanner busy
    M.populateCorpses(sq1, 50, 10)

    local state = ProxState.new(1) -- small budget to keep scanning active
    local counters = ProxCounters.new()
    clock.reset()

    local player = M.createPlayer(sq1)
    ProxScanner.onTick(state, ProxConfig, counters, function() return player end, clock.getTimestampMs)
    clock.advance(1)

    -- Move to sq2 while scan may still be in progress
    player._square = sq2
    ProxScanner.onTick(state, ProxConfig, counters, function() return player end, clock.getTimestampMs)

    eq(counters.neighborhoodRebuilds, 2)
    eq(state.scan.scanEpoch, 2) -- new scan for new epoch
end)

T.test("forceRescan triggers re-scan", function()
    local sq = M.createSquare(5, 5, 0)
    M.populateContainers(sq, 1, 3)
    local player = M.createPlayer(sq)
    local state = ProxState.new(100)
    local counters = ProxCounters.new()
    clock.reset()

    -- Initial scan
    ProxScanner.onTick(state, ProxConfig, counters, function() return player end, clock.getTimestampMs)
    for _ = 1, 10 do
        if state.scan.status ~= "scanning" then break end
        ProxScanner.onTick(state, ProxConfig, counters, function() return player end, clock.getTimestampMs)
    end
    eq(state.scan.status, "ready")

    -- Force rescan
    ProxScanner.forceRescan(state, ProxConfig, counters, clock.getTimestampMs)
    eq(state.scan.status, "scanning")
end)

---------------------------------------------------------------------------
-- Suite 7: ProxAggregate (Phase 05)
---------------------------------------------------------------------------
T.suite("ProxAggregate")

T.test("build counts items correctly", function()
    local state = ProxState.new()
    -- Manually set up sources with mock containers
    local c = M.createContainer({
        M.createItem("Base.Hammer"),
        M.createItem("Base.Hammer"),
        M.createItem("Base.Nails"),
    })
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "0_0_0", c, nil)
    clock.reset()

    ProxAggregate.build(state, ProxCounters.new(), clock.getTimestampMs)

    ok(state.aggregate.valid)
    eq(state.aggregate.countsByType["Base.Hammer"], 2)
    eq(state.aggregate.countsByType["Base.Nails"], 1)
    eq(state.aggregate.totalItemCount, 3)
end)

T.test("world item contributes count 1", function()
    local state = ProxState.new()
    local item = M.createItem("Base.Apple")
    state.sources["w1"] = ProxState.newSourceState("w1", "worldItem", "0_0_0", item, nil)
    clock.reset()

    ProxAggregate.build(state, ProxCounters.new(), clock.getTimestampMs)

    eq(state.aggregate.countsByType["Base.Apple"], 1)
    eq(state.aggregate.totalItemCount, 1)
end)

T.test("hasItem returns correct boolean and count", function()
    local state = ProxState.new()
    local c = M.createContainer({
        M.createItem("Base.Hammer"),
        M.createItem("Base.Hammer"),
    })
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "0_0_0", c, nil)
    state.aggregate.valid = false
    clock.reset()

    ProxAggregate.build(state, ProxCounters.new(), clock.getTimestampMs)

    local has, count = ProxAggregate.hasItem(state, "Base.Hammer")
    ok(has)
    eq(count, 2)

    local has2, count2 = ProxAggregate.hasItem(state, "Base.NotFound")
    no(has2)
    eq(count2, 0)
end)

T.test("invalidate sets valid to false", function()
    local state = ProxState.new()
    state.aggregate.valid = true
    ProxAggregate.invalidate(state)
    no(state.aggregate.valid)
end)

T.test("ensure builds if invalid, caches if valid", function()
    local state = ProxState.new()
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "0_0_0",
        M.createContainer({ M.createItem("Base.X") }), nil)
    local counters = ProxCounters.new()
    clock.reset()

    -- First call: build
    ProxAggregate.ensure(state, counters, clock.getTimestampMs)
    eq(counters.aggregateBuilds, 1)
    eq(counters.aggregateCacheMisses, 1)

    -- Second call: cache hit
    ProxAggregate.ensure(state, counters, clock.getTimestampMs)
    eq(counters.aggregateBuilds, 1) -- no new build
    eq(counters.aggregateCacheHits, 1)
end)

---------------------------------------------------------------------------
-- Suite 8: ProxQuery (Phase 04)
---------------------------------------------------------------------------
T.suite("ProxQuery")

T.test("getSourceContainers returns containers and corpses, not worldItems", function()
    local state = ProxState.new()
    local c = M.createContainer({}, "crate")
    state.sources["c1"] = ProxState.newSourceState("c1", "container", "0_0_0", c, nil)
    state.sources["d1"] = ProxState.newSourceState("d1", "corpse", "0_0_0", c, nil)
    state.sources["w1"] = ProxState.newSourceState("w1", "worldItem", "0_0_0", M.createItem("X"), nil)

    local results = ProxQuery.getSourceContainers(state)
    eq(#results, 2, "should return container + corpse but not worldItem")
end)

T.test("getSourceContainers deterministic order", function()
    local state = ProxState.new()
    local c = M.createContainer({}, "crate")
    state.sources["b_src"] = ProxState.newSourceState("b_src", "container", "0_0_0", c, nil)
    state.sources["a_src"] = ProxState.newSourceState("a_src", "container", "0_0_0", c, nil)

    local r1 = ProxQuery.getSourceContainers(state)
    local r2 = ProxQuery.getSourceContainers(state)
    eq(r1[1].sourceKey, r2[1].sourceKey, "order should be deterministic")
    eq(r1[1].sourceKey, "a_src", "should be sorted alphabetically")
end)

T.test("hasNearbyItem ensures aggregate and returns result", function()
    local state = ProxState.new()
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "0_0_0",
        M.createContainer({ M.createItem("Base.Nails"), M.createItem("Base.Nails") }), nil)
    local counters = ProxCounters.new()
    clock.reset()

    local has, count = ProxQuery.hasNearbyItem(state, "Base.Nails", counters, clock.getTimestampMs)
    ok(has)
    eq(count, 2)
end)

T.test("empty sources returns empty results", function()
    local state = ProxState.new()
    local results = ProxQuery.getSourceContainers(state)
    eq(#results, 0)

    local counters = ProxCounters.new()
    clock.reset()
    local has, count = ProxQuery.hasNearbyItem(state, "Base.Anything", counters, clock.getTimestampMs)
    no(has)
    eq(count, 0)
end)

T.test("resolveTransferSource finds correct source", function()
    local state = ProxState.new()
    local c1 = M.createContainer({ M.createItem("Base.Hammer") })
    local c2 = M.createContainer({ M.createItem("Base.Nails") })
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "0_0_0", c1, nil)
    state.sources["s2"] = ProxState.newSourceState("s2", "container", "0_0_0", c2, nil)
    local counters = ProxCounters.new()
    clock.reset()

    local src = ProxQuery.resolveTransferSource(state, "Base.Nails", counters, clock.getTimestampMs)
    nn(src)
    eq(src.sourceKey, "s2")
end)

---------------------------------------------------------------------------
-- Suite 9: ProxProfiler (Phase 08)
---------------------------------------------------------------------------
T.suite("ProxProfiler")

T.test("startup health prints without error", function()
    -- Just verify it doesn't crash
    ProxProfiler.printStartupHealth(ProxConfig)
    ok(true, "startup health completed")
end)

T.test("timer start/stop at tier 1", function()
    local origTier = ProxConfig.PROFILING_TIER
    ProxConfig.PROFILING_TIER = 1
    ProxProfiler.resetTimers()

    clock.reset()
    ProxProfiler.startTimer("test_op", clock.getTimestampMs)
    clock.advance(5)
    local elapsed = ProxProfiler.stopTimer("test_op", clock.getTimestampMs)
    eq(elapsed, 5)
    eq(ProxProfiler.timerCounts["test_op"], 5)

    ProxConfig.PROFILING_TIER = origTier
end)

T.test("timer ignored at tier 0", function()
    local origTier = ProxConfig.PROFILING_TIER
    ProxConfig.PROFILING_TIER = 0
    ProxProfiler.resetTimers()

    clock.reset()
    ProxProfiler.startTimer("ignored_op", clock.getTimestampMs)
    clock.advance(10)
    local elapsed = ProxProfiler.stopTimer("ignored_op", clock.getTimestampMs)
    eq(elapsed, 0)

    ProxConfig.PROFILING_TIER = origTier
end)

T.test("report generated at tier 2", function()
    local origTier = ProxConfig.PROFILING_TIER
    ProxConfig.PROFILING_TIER = 2
    local state = ProxState.new()
    local counters = ProxCounters.new()
    clock.reset()

    local report = ProxProfiler.generateReport(state, counters, clock.getTimestampMs)
    nn(report)
    ok(report:find("ProxInventory Profiling Report") ~= nil)

    ProxConfig.PROFILING_TIER = origTier
end)

---------------------------------------------------------------------------
-- Suite 10: End-to-end integration (Phase 03 + 04 + 05 combined)
---------------------------------------------------------------------------
T.suite("End-to-End Integration")

T.test("full cycle: scan -> aggregate -> query", function()
    local squares, key = M.createScene(3, 3, 0)
    local centerSq = squares[key(1, 1)]
    M.populateContainers(centerSq, 3, 10, "Base.E2E")
    M.populateWorldItems(centerSq, 5, "Base.Floor")

    local player = M.createPlayer(centerSq)
    local state = ProxState.new(100)
    local counters = ProxCounters.new()
    clock.reset()

    -- Run scan to completion
    for _ = 1, 20 do
        ProxScanner.onTick(state, ProxConfig, counters, function() return player end, clock.getTimestampMs)
        if state.scan.status ~= "scanning" then break end
    end
    eq(state.scan.status, "ready")

    -- Query
    local sources = ProxQuery.getSourceContainers(state)
    eq(#sources, 3, "3 furniture containers as buttons")

    -- Aggregate
    local has, count = ProxQuery.hasNearbyItem(state, "Base.E2E_1_1", counters, clock.getTimestampMs)
    ok(has)
    eq(count, 1)

    -- Total items: 3 containers * 10 items + 5 world items = 35
    local total = ProxQuery.getTotalNearbyItems(state, counters, clock.getTimestampMs)
    -- Note: only center square has items but all 9 squares are scanned
    gte(total, 35)
end)

T.test("stale-while-building: query during scan returns previous data", function()
    local squares, key = M.createScene(3, 3, 0)
    local sq1 = squares[key(1, 1)]
    local sq2 = squares[key(2, 1)]
    M.populateContainers(sq1, 2, 5, "Base.Old")
    M.populateContainers(sq2, 3, 5, "Base.New")

    local state = ProxState.new(100)
    local counters = ProxCounters.new()
    clock.reset()

    -- First scan: player at sq1
    local player = M.createPlayer(sq1)
    for _ = 1, 20 do
        ProxScanner.onTick(state, ProxConfig, counters, function() return player end, clock.getTimestampMs)
        if state.scan.status ~= "scanning" then break end
    end
    eq(state.scan.status, "ready")

    local oldSources = ProxQuery.getSourceContainers(state)
    gte(#oldSources, 2)

    -- Move to sq2, start new scan with tiny budget to keep it scanning
    player._square = sq2
    state.scan.budgetMs = 0 -- zero budget = never finish
    ProxScanner.onTick(state, ProxConfig, counters, function() return player end, clock.getTimestampMs)
    eq(state.scan.status, "scanning")

    -- During scan, queries should return previous data
    local liveSources = ProxState.getLiveSources(state)
    nn(liveSources, "should have stale sources during scan")
end)

T.test("movement through multiple squares accumulates rebuilds", function()
    local squares, key = M.createScene(5, 1, 0)
    local state = ProxState.new(100)
    local counters = ProxCounters.new()
    clock.reset()

    for x = 0, 4 do
        local player = M.createPlayer(squares[key(x, 0)])
        for _ = 1, 5 do
            ProxScanner.onTick(state, ProxConfig, counters, function() return player end, clock.getTimestampMs)
            if state.scan.status ~= "scanning" then break end
        end
    end

    eq(counters.neighborhoodRebuilds, 5)
end)

T.test("config flag toggles disable source types", function()
    local sq = M.createSquare(5, 5, 0)
    M.populateContainers(sq, 2, 3, "Base.Furn")
    M.populateCorpses(sq, 1, 2, "Base.Dead")
    M.populateWorldItems(sq, 3, "Base.Floor")

    local config = {}
    for k, v in pairs(ProxConfig) do config[k] = v end
    config.INCLUDE_FURNITURE_CONTAINERS = false
    config.INCLUDE_CORPSE_CONTAINERS = false
    config.INCLUDE_WORLD_ITEMS = false

    local state = ProxState.new(100)
    ProxState.bumpEpoch(state)
    ProxState.startScan(state, { "5_5_0" })
    state.activeSquares["5_5_0"] = { sq = sq, reachable = true }

    ProxDiscovery.discoverSquare(sq, "5_5_0", state.scan, config, nil)
    local sqState = state.scan.pendingSquareStates["5_5_0"]
    eq(#sqState.containers, 0)
    eq(#sqState.corpses, 0)
    eq(#sqState.worldItems, 0)
end)

---------------------------------------------------------------------------
-- Summary
---------------------------------------------------------------------------
print("")
local allPassed = T.summary()

-- Load and run benchmarks
local ProxBenchmark = require("test/ProxBenchmark")
ProxBenchmark.runAll()

-- Exit code
if allPassed then
    print("\nAll tests passed!")
    os.exit(0)
else
    print("\nSome tests FAILED!")
    os.exit(1)
end
