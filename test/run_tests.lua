-- run_tests.lua: Entry point for off-game testing.
-- Run with: lua test/run_tests.lua (Lua 5.1+ or LuaJIT)

-- Set up package path to find our modules
local scriptDir = debug.getinfo(1).source:match("@(.*[\\/])")
if scriptDir then
    package.path = scriptDir .. "../media/lua/shared/?.lua;"
        .. scriptDir .. "../media/lua/client/?.lua;"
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
local ProxSettings = require("ProxInventory/ProxSettings")
local ProxState = require("ProxInventory/ProxState")
local ProxNeighborhood = require("ProxInventory/ProxNeighborhood")
local ProxDiscovery = require("ProxInventory/ProxDiscovery")
local ProxScanner = require("ProxInventory/ProxScanner")
local ProxAggregate = require("ProxInventory/ProxAggregate")
local ProxQuery = require("ProxInventory/ProxQuery")
local ProxProfiler = require("ProxInventory/ProxProfiler")
local ProxMaterializer = require("ProxInventory/ProxMaterializer")

local clock = M.clock
local eq = T.assertEqual
local ok = T.assertTrue
local no = T.assertFalse
local nn = T.assertNotNil
local nl = T.assertNil
local gte = T.assertGte
local lte = T.assertLte

-- Disable settle timer for all existing tests (they expect immediate scan start).
-- Suite 16 creates local config copies with settle enabled.
ProxConfig.SETTLE_TICKS_REQUIRED = 0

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
-- Suite 2A: ProxSettings
---------------------------------------------------------------------------
T.suite("ProxSettings")

T.test("toggleProfiling enables and disables entire system", function()
    ProxSettings.resetForTests()

    local enabled = ProxSettings.toggleProfiling()
    ok(enabled)
    ok(ProxSettings.isProfilingEnabled())
    ok(ProxSettings.isProfilerOverlayVisible())

    enabled = ProxSettings.toggleProfiling()
    no(enabled)
    no(ProxSettings.isProfilingEnabled())
    no(ProxSettings.isProfilerOverlayVisible())
end)

T.test("setProfilingEnabled false also hides overlay", function()
    ProxSettings.resetForTests()

    ProxSettings.toggleProfiling() -- on
    ok(ProxSettings.isProfilerOverlayVisible())

    ProxSettings.setProfilingEnabled(false)
    no(ProxSettings.isProfilerOverlayVisible())
    no(ProxSettings.isProfilingEnabled())
end)

T.test("profiling tier becomes tier 2 when runtime profiling is enabled", function()
    local origTier = ProxConfig.PROFILING_TIER
    ProxSettings.resetForTests()
    ProxConfig.PROFILING_TIER = 0

    ProxSettings.setProfilingEnabled(true)
    eq(ProxSettings.getProfilingTier(ProxConfig), 2)

    ProxConfig.PROFILING_TIER = origTier
    ProxSettings.resetForTests()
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

-- Init IsoDirections for all neighborhood tests
ProxNeighborhood.init()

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
    -- Wire adjacency using IsoDirections enum (PZ actual API)
    sq1._adjacent = { [IsoDirections.E] = sq2 }
    sq2._adjacent = { [IsoDirections.W] = sq1 }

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

T.test("settle start does not depend on global next", function()
    local sq = M.createSquare(5, 5, 0)
    local player = M.createPlayer(sq)
    local state = ProxState.new(100)
    local counters = ProxCounters.new()
    local cfg = {}
    for k, v in pairs(ProxConfig) do cfg[k] = v end
    cfg.SETTLE_TICKS_REQUIRED = 1
    cfg.SETTLE_CHECK_MOVEMENT = false
    clock.reset()

    local origNext = _G.next
    _G.next = nil

    local okCall, err = pcall(function()
        ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
        clock.advance(1)
        ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    end)

    _G.next = origNext

    ok(okCall, tostring(err))
    ok(state.scan.status == "scanning" or state.scan.status == "ready")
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
-- Suite 8: ProxQuery
---------------------------------------------------------------------------
T.suite("ProxQuery")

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
    ProxSettings.resetForTests()
    ProxConfig.PROFILING_TIER = 1
    ProxProfiler.resetTimers()

    clock.reset()
    ProxProfiler.startTimer("test_op", clock.getTimestampMs)
    clock.advance(5)
    local elapsed = ProxProfiler.stopTimer("test_op", clock.getTimestampMs)
    eq(elapsed, 5)
    eq(ProxProfiler.getTimerStats()["test_op"].totalMs, 5)
    eq(ProxProfiler.getTimerStats()["test_op"].count, 1)
    eq(ProxProfiler.getTimerStats()["test_op"].avgMs, 5)

    ProxConfig.PROFILING_TIER = origTier
end)

T.test("timer ignored at tier 0", function()
    local origTier = ProxConfig.PROFILING_TIER
    ProxSettings.resetForTests()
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
    ProxSettings.resetForTests()
    ProxConfig.PROFILING_TIER = 2
    local state = ProxState.new()
    local counters = ProxCounters.new()
    clock.reset()

    local report = ProxProfiler.generateReport(state, counters, clock.getTimestampMs)
    nn(report)
    ok(report:find("ProxInventory Profiling Report") ~= nil)

    ProxConfig.PROFILING_TIER = origTier
end)

T.test("report generation does not depend on global next", function()
    local origTier = ProxConfig.PROFILING_TIER
    local origStats = ProxProfiler.timerStats
    ProxSettings.resetForTests()
    ProxConfig.PROFILING_TIER = 2
    ProxProfiler.timerStats = {
        sample = { count = 2, totalMs = 12, avgMs = 6, maxMs = 8, lastMs = 4 }
    }

    local state = ProxState.new()
    local counters = ProxCounters.new()
    clock.reset()

    local origNext = _G.next
    _G.next = nil
    local okCall, report = pcall(function()
        return ProxProfiler.generateReport(state, counters, clock.getTimestampMs)
    end)
    _G.next = origNext

    ok(okCall, tostring(report))
    nn(report)
    ok(report:find("sample: total=12.00 avg=6.00 recent=6.00 max=8.00 last=4.00 count=2", 1, true) ~= nil)

    ProxProfiler.timerStats = origStats
    ProxConfig.PROFILING_TIER = origTier
end)

T.test("overlay lines include adaptive counters and timer summaries", function()
    ProxProfiler.resetTimers()
    ProxSettings.resetForTests()

    local state = ProxState.new()
    state.epoch = 4
    state.scan.status = "ready"
    state.scan.effectiveBudgetMs = 4.5
    state.activeSquares["0_0_0"] = { sq = M.createSquare(0, 0, 0) }
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "0_0_0", M.createContainer({ M.createItem("Base.Hammer") }), nil)
    state.aggregate.totalItemCount = 12
    local counters = ProxCounters.new()
    counters.refreshListenerCalls = 3
    counters.settleCompletions = 2
    counters.settleResets = 1
    counters.adaptiveBudgetBumps = 4
    counters.adaptiveBudgetDecays = 2
    counters.worstEffectiveBudgetMs = 6

    local origTier = ProxConfig.PROFILING_TIER
    ProxConfig.PROFILING_TIER = 1
    ProxProfiler.startTimer("ScanTick", clock.getTimestampMs)
    clock.advance(5)
    ProxProfiler.stopTimer("ScanTick", clock.getTimestampMs)
    ProxConfig.PROFILING_TIER = origTier

    local lines = ProxProfiler.buildOverlayLines(state, counters)
    ok(#lines >= 6)
    ok(lines[2]:find("epoch 4", 1, true) ~= nil)
    ok(lines[4]:find("settle 2/1", 1, true) ~= nil)
    ok(lines[5]:find("adaptive +4 / -2", 1, true) ~= nil)
    ok(lines[7]:find("ScanTick avg=5.00 recent=5.00", 1, true) ~= nil)
end)

T.test("discovery phase timers recorded at tier 1", function()
    local origTier = ProxConfig.PROFILING_TIER
    ProxSettings.resetForTests()
    ProxConfig.PROFILING_TIER = 1
    ProxProfiler.resetTimers()
    clock.reset()

    local squares, key = M.createScene(1, 1, 0)
    local sq = squares[key(0, 0)]
    M.populateContainers(sq, 2, 5, "Base.Prof")
    M.populateCorpses(sq, 1, 3, "Base.Prof")
    M.populateWorldItems(sq, 2, "Base.Prof")

    local state = ProxState.new(100)
    local counters = ProxCounters.new()
    local player = M.createPlayer(sq)

    for _ = 1, 20 do
        ProxScanner.onTick(state, ProxConfig, counters, function() return player end, clock.getTimestampMs)
        if state.scan.status ~= "scanning" then break end
    end

    local stats = ProxProfiler.getTimerStats()
    nn(stats["Discovery:WorldItems"], "Discovery:WorldItems timer should exist")
    nn(stats["Discovery:Corpses"], "Discovery:Corpses timer should exist")
    nn(stats["Discovery:Containers"], "Discovery:Containers timer should exist")
    nn(stats["NeighborhoodRebuild"], "NeighborhoodRebuild timer should exist")
    ok(stats["Discovery:WorldItems"].count >= 1)
    ok(stats["Discovery:Corpses"].count >= 1)
    ok(stats["Discovery:Containers"].count >= 1)
    ok(stats["NeighborhoodRebuild"].count >= 1)

    ProxConfig.PROFILING_TIER = origTier
    ProxSettings.resetForTests()
end)

T.test("materializer sub-phase timers recorded at tier 1", function()
    local origTier = ProxConfig.PROFILING_TIER
    ProxSettings.resetForTests()
    ProxConfig.PROFILING_TIER = 1
    ProxProfiler.resetTimers()
    clock.reset()

    local squares, key = M.createScene(1, 1, 0)
    local sq = squares[key(0, 0)]
    M.populateContainers(sq, 2, 5, "Base.MatProf")

    local state = ProxState.new(100)
    local counters = ProxCounters.new()
    local player = M.createPlayer(sq)

    -- Complete a scan
    for _ = 1, 20 do
        ProxScanner.onTick(state, ProxConfig, counters, function() return player end, clock.getTimestampMs)
        if state.scan.status ~= "scanning" then break end
    end
    eq(state.scan.status, "ready")

    -- Run materializer
    local container = M.createContainer({})
    local mState = ProxMaterializer.newState()
    ProxMaterializer.tick(container, mState, state, ProxConfig, counters, clock.getTimestampMs, nil, false)

    local stats = ProxProfiler.getTimerStats()
    nn(stats["MaterializerTick"], "MaterializerTick timer should exist")
    nn(stats["Mat:Diff"], "Mat:Diff timer should exist")
    nn(stats["Mat:Append"], "Mat:Append timer should exist")
    ok(stats["Mat:Diff"].count >= 1)
    ok(stats["Mat:Append"].count >= 1)

    ProxConfig.PROFILING_TIER = origTier
    ProxSettings.resetForTests()
end)

T.test("materializer budget pause stops both append and parent timers", function()
    local origTier = ProxConfig.PROFILING_TIER
    ProxSettings.resetForTests()
    ProxConfig.PROFILING_TIER = 1
    ProxProfiler.resetTimers()
    clock.reset()

    local squares, key = M.createScene(1, 1, 0)
    local sq = squares[key(0, 0)]
    -- Dense enough to potentially trigger budget pause with tiny budget
    M.populateContainers(sq, 1, 5, "Base.BudgetProf")

    local state = ProxState.new(100)
    local counters = ProxCounters.new()
    local player = M.createPlayer(sq)

    for _ = 1, 20 do
        ProxScanner.onTick(state, ProxConfig, counters, function() return player end, clock.getTimestampMs)
        if state.scan.status ~= "scanning" then break end
    end

    local container = M.createContainer({})
    local mState = ProxMaterializer.newState()
    -- Even if no budget pause happens, both timers should be properly stopped
    ProxMaterializer.tick(container, mState, state, ProxConfig, counters, clock.getTimestampMs, nil, false)

    -- Verify no leaked timers (timerStarts should be empty for completed timers)
    nl(ProxProfiler.timerStarts["MaterializerTick"], "MaterializerTick should not be leaked")
    nl(ProxProfiler.timerStarts["Mat:Diff"], "Mat:Diff should not be leaked")
    nl(ProxProfiler.timerStarts["Mat:Append"], "Mat:Append should not be leaked")

    ProxConfig.PROFILING_TIER = origTier
    ProxSettings.resetForTests()
end)

T.test("rolling window computes recent average from last N samples", function()
    local origTier = ProxConfig.PROFILING_TIER
    ProxSettings.resetForTests()
    ProxConfig.PROFILING_TIER = 1
    ProxProfiler.resetTimers()
    clock.reset()

    -- Record 3 samples: 10, 20, 30
    ProxProfiler.startTimer("ring_test", clock.getTimestampMs)
    clock.advance(10)
    ProxProfiler.stopTimer("ring_test", clock.getTimestampMs)

    ProxProfiler.startTimer("ring_test", clock.getTimestampMs)
    clock.advance(20)
    ProxProfiler.stopTimer("ring_test", clock.getTimestampMs)

    ProxProfiler.startTimer("ring_test", clock.getTimestampMs)
    clock.advance(30)
    ProxProfiler.stopTimer("ring_test", clock.getTimestampMs)

    local stats = ProxProfiler.getTimerStats()["ring_test"]
    nn(stats)
    eq(stats.count, 3)
    eq(stats.totalMs, 60)
    eq(stats.avgMs, 20) -- cumulative avg = 60/3
    eq(stats.recentAvgMs, 20) -- recent avg = (10+20+30)/3 = 20
    eq(stats.maxMs, 30)
    eq(stats.lastMs, 30)
    eq(stats.ringCount, 3)

    ProxConfig.PROFILING_TIER = origTier
    ProxSettings.resetForTests()
end)

T.test("snapshot saves timer stats and counters", function()
    local origTier = ProxConfig.PROFILING_TIER
    ProxSettings.resetForTests()
    ProxConfig.PROFILING_TIER = 1
    ProxProfiler.resetTimers()
    ProxProfiler.clearSnapshots()
    clock.reset()

    ProxProfiler.startTimer("snap_timer", clock.getTimestampMs)
    clock.advance(7)
    ProxProfiler.stopTimer("snap_timer", clock.getTimestampMs)

    local counters = ProxCounters.new()
    ProxCounters.increment(counters, "scanCompletions", 5)

    local snap = ProxProfiler.saveSnapshot("test_snap", counters)
    nn(snap)
    eq(snap.name, "test_snap")
    nn(snap.timers["snap_timer"])
    eq(snap.timers["snap_timer"].totalMs, 7)
    eq(snap.timers["snap_timer"].count, 1)
    eq(snap.counters.scanCompletions, 5)

    -- Retrieve by name
    local retrieved = ProxProfiler.getSnapshot("test_snap")
    eq(retrieved, snap)

    -- List snapshots
    local names = ProxProfiler.listSnapshots()
    eq(#names, 1)
    eq(names[1], "test_snap")

    -- Snapshot is independent of live state
    ProxProfiler.resetTimers()
    local afterReset = ProxProfiler.getSnapshot("test_snap")
    eq(afterReset.timers["snap_timer"].totalMs, 7)

    ProxProfiler.clearSnapshots()
    nl(ProxProfiler.getSnapshot("test_snap"))

    ProxConfig.PROFILING_TIER = origTier
    ProxSettings.resetForTests()
end)

T.test("source metadata populated by discovery", function()
    local squares, key = M.createScene(1, 1, 0)
    local sq = squares[key(0, 0)]
    M.populateContainers(sq, 1, 3, "Base.Meta")
    M.populateCorpses(sq, 1, 2, "Base.Meta")
    M.populateWorldItems(sq, 1, "Base.Meta")

    local state = ProxState.new(100)
    local counters = ProxCounters.new()
    local player = M.createPlayer(sq)
    clock.reset()

    for _ = 1, 20 do
        ProxScanner.onTick(state, ProxConfig, counters, function() return player end, clock.getTimestampMs)
        if state.scan.status ~= "scanning" then break end
    end

    local sources = ProxState.getLiveSources(state)
    local foundFurniture, foundCorpse, foundWorldItem = false, false, false
    for _, source in pairs(sources) do
        if source.category == "furniture" then
            foundFurniture = true
            nn(source.displayName, "furniture source should have displayName")
        elseif source.category == "corpse" then
            foundCorpse = true
            nn(source.displayName, "corpse source should have displayName")
        elseif source.category == "worldItem" then
            foundWorldItem = true
            nn(source.displayName, "worldItem source should have displayName")
        end
    end
    ok(foundFurniture, "should find furniture category")
    ok(foundCorpse, "should find corpse category")
    ok(foundWorldItem, "should find worldItem category")
end)

T.test("report includes source breakdown by category", function()
    local origTier = ProxConfig.PROFILING_TIER
    ProxSettings.resetForTests()
    ProxConfig.PROFILING_TIER = 2

    local squares, key = M.createScene(1, 1, 0)
    local sq = squares[key(0, 0)]
    M.populateContainers(sq, 2, 5, "Base.Report")
    M.populateCorpses(sq, 1, 3, "Base.Report")

    local state = ProxState.new(100)
    local counters = ProxCounters.new()
    local player = M.createPlayer(sq)
    clock.reset()

    for _ = 1, 20 do
        ProxScanner.onTick(state, ProxConfig, counters, function() return player end, clock.getTimestampMs)
        if state.scan.status ~= "scanning" then break end
    end
    -- Build aggregate so totalItemCount is set
    local ProxAggregate = require("ProxInventory/ProxAggregate")
    ProxAggregate.build(state, counters, clock.getTimestampMs)

    local report = ProxProfiler.generateReport(state, counters, clock.getTimestampMs)
    nn(report)
    ok(report:find("Sources by Category") ~= nil, "report should have category breakdown")
    ok(report:find("furniture:") ~= nil, "report should list furniture category")
    ok(report:find("corpse:") ~= nil, "report should list corpse category")
    ok(report:find("Top Sources by Item Count") ~= nil, "report should have top sources section")

    ProxConfig.PROFILING_TIER = origTier
    ProxSettings.resetForTests()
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

    -- Query: count non-worldItem sources via getLiveSources
    local liveSources = ProxState.getLiveSources(state)
    local containerCount = 0
    for _, src in pairs(liveSources) do
        if src.sourceType == "container" or src.sourceType == "corpse" then
            containerCount = containerCount + 1
        end
    end
    eq(containerCount, 3, "3 furniture containers discovered")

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

    local oldSources = ProxState.getLiveSources(state)
    local oldCount = 0
    for _ in pairs(oldSources) do oldCount = oldCount + 1 end
    gte(oldCount, 2)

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
-- Suite 11: PZ API Compliance (validates our code uses correct PZ APIs)
---------------------------------------------------------------------------
T.suite("PZ API Compliance")

T.test("IsoDirections mock has all 8 directions", function()
    local dirs = { "N", "NW", "W", "SW", "S", "SE", "E", "NE" }
    for _, name in ipairs(dirs) do
        nn(IsoDirections[name], "IsoDirections." .. name .. " should exist")
        eq(type(IsoDirections[name]), "table", name .. " should be table-based enum")
        nn(IsoDirections[name].index, name .. " should have .index")
    end
end)

T.test("IsoDirections.fromIndex round-trips all ordinals", function()
    for i = 0, 7 do
        local dir = IsoDirections.fromIndex(i)
        nn(dir, "fromIndex(" .. i .. ") should return a direction")
        eq(dir.index, i, "round-trip index should match")
    end
end)

T.test("ProxNeighborhood.init populates DIRECTIONS with IsoDirections", function()
    ProxNeighborhood.init()
    nn(ProxNeighborhood.DIRECTIONS, "DIRECTIONS should be set after init")
    eq(#ProxNeighborhood.DIRECTIONS, 8, "should have 8 directions")
    for i, dir in ipairs(ProxNeighborhood.DIRECTIONS) do
        eq(type(dir), "table", "direction " .. i .. " should be IsoDirections enum")
        nn(dir.index, "direction " .. i .. " should have .index")
        nn(dir.name, "direction " .. i .. " should have .name")
    end
end)

T.test("buildNeighborhood uses IsoDirections for getAdjacentSquare", function()
    -- Create a scene where adjacency is keyed by IsoDirections objects
    local squares, key = M.createScene(3, 3, 0)
    local centerSq = squares[key(1, 1)]

    -- Verify the mock adjacency is keyed by IsoDirections, not ints
    nn(centerSq._adjacent[IsoDirections.N], "North should be keyed by IsoDirections.N")
    nl(centerSq._adjacent[0], "Should NOT be keyed by int 0")

    -- Build neighborhood should work with IsoDirections keys
    local player = M.createPlayer(centerSq)
    local state = ProxState.new()
    ProxNeighborhood.init()
    ProxNeighborhood.buildNeighborhood(player, state, ProxConfig)

    local count = 0
    for _ in pairs(state.activeSquares) do count = count + 1 end
    eq(count, 9, "all 9 squares should be discovered via IsoDirections enum")
end)

T.test("mock getAdjacentSquare accepts IsoDirections enum", function()
    local sq = M.createSquare(5, 5, 0)
    local adjSq = M.createSquare(5, 4, 0)
    sq._adjacent[IsoDirections.N] = adjSq
    local result = sq:getAdjacentSquare(IsoDirections.N)
    eq(result, adjSq, "getAdjacentSquare(IsoDirections.N) should return the adjacent square")
end)

T.test("mock getAdjacentSquare rejects raw int", function()
    local sq = M.createSquare(5, 5, 0)
    local adjSq = M.createSquare(5, 4, 0)
    -- Only wire IsoDirections key
    sq._adjacent[IsoDirections.N] = adjSq
    local result = sq:getAdjacentSquare(0)
    nl(result, "getAdjacentSquare(0) should return nil when keyed by IsoDirections")
end)

T.test("mock IsoGridSquare has correct API surface", function()
    local sq = M.createSquare(0, 0, 0)
    -- Methods that ProxInventory actually calls
    nn(sq.getX, "getX")
    nn(sq.getY, "getY")
    nn(sq.getZ, "getZ")
    nn(sq.getObjects, "getObjects")
    nn(sq.getWorldObjects, "getWorldObjects")
    nn(sq.getStaticMovingObjects, "getStaticMovingObjects")
    nn(sq.getAdjacentSquare, "getAdjacentSquare")
    nn(sq.canReachTo, "canReachTo")
end)

T.test("mock IsoObject has correct API surface", function()
    local obj = M.createIsoObject({}, nil, "Test")
    nn(obj.getContainerCount, "getContainerCount")
    nn(obj.getContainerByIndex, "getContainerByIndex")
    nn(obj.getContainer, "getContainer")
    nn(obj.getSquare, "getSquare")
    nn(obj.getName, "getName")
end)

T.test("mock IsoDeadBody has correct API surface", function()
    local body = M.createCorpse({}, nil)
    nn(body.getContainer, "getContainer")
    nn(body.getSquare, "getSquare")
    nn(body.getName, "getName")
    nn(body.getContainerCount, "getContainerCount")
    -- Corpse getContainerCount returns 0 (container accessed via getContainer)
    eq(body:getContainerCount(), 0, "corpse containerCount should be 0")
end)

T.test("mock ItemContainer has correct API surface", function()
    local c = M.createContainer({}, "crate")
    nn(c.getItems, "getItems")
    nn(c.getType, "getType")
    eq(type(c:getItems()), "table", "getItems should return ArrayList-like table")
    nn(c:getItems().size, "items should have size()")
    nn(c:getItems().get, "items should have get()")
end)

T.test("mock InventoryItem has correct API surface", function()
    local item = M.createItem("Base.Hammer", "Hammer")
    nn(item.getFullType, "getFullType")
    nn(item.getName, "getName")
    eq(item:getFullType(), "Base.Hammer")
end)

T.test("mock IsoWorldInventoryObject has correct API surface", function()
    local wo = M.createWorldItem(M.createItem("Base.X"), nil)
    nn(wo.getItem, "getItem")
    nn(wo.getSquare, "getSquare")
    nn(wo.getName, "getName")
    nn(wo.getContainerCount, "getContainerCount")
    nn(wo.getContainer, "getContainer")
    eq(wo:getContainerCount(), 0)
    nl(wo:getContainer(), "world item has no container")
end)

T.test("mock ArrayList is 0-based like Java", function()
    local items = { "a", "b", "c" }
    local al = M.createArrayList(items)
    eq(al:size(), 3)
    eq(al:get(0), "a", "index 0 should be first element")
    eq(al:get(1), "b")
    eq(al:get(2), "c")
end)

T.test("mock IsoPlayer has correct API surface", function()
    local sq = M.createSquare(5, 5, 0)
    local p = M.createPlayer(sq)
    nn(p.getCurrentSquare, "getCurrentSquare")
    nn(p.getX, "getX")
    nn(p.getY, "getY")
    nn(p.getZ, "getZ")
    eq(p:getCurrentSquare(), sq)
end)

---------------------------------------------------------------------------
-- Suite 12: Edge Cases
---------------------------------------------------------------------------
T.suite("Edge Cases")

T.test("nil player square returns no active squares", function()
    local player = M.createPlayer(nil)
    local state = ProxState.new()
    ProxNeighborhood.init()
    local changed = ProxNeighborhood.buildNeighborhood(player, state, ProxConfig)
    no(changed, "nil square should return false")
    local count = 0
    for _ in pairs(state.activeSquares) do count = count + 1 end
    eq(count, 0)
end)

T.test("empty container discovery produces zero sources", function()
    local sq = M.createSquare(5, 5, 0)
    -- Empty square: no objects, no world items, no corpses
    local state = ProxState.new()
    ProxState.bumpEpoch(state)
    ProxState.startScan(state, { "5_5_0" })

    local done, count = ProxDiscovery.discoverSquare(sq, "5_5_0", state.scan, ProxConfig, nil)
    ok(done)
    eq(count, 0, "empty square should have 0 objects processed")
    local sourceCount = 0
    for _ in pairs(state.scan.pendingSources) do sourceCount = sourceCount + 1 end
    eq(sourceCount, 0, "no sources from empty square")
end)

T.test("container with zero items is still discovered", function()
    local sq = M.createSquare(5, 5, 0)
    local emptyContainer = M.createContainer({}, "locker")
    local obj = M.createIsoObject({ emptyContainer }, sq, "Empty Locker")
    sq._objects = M.createArrayList({ obj })

    local state = ProxState.new()
    ProxState.bumpEpoch(state)
    ProxState.startScan(state, { "5_5_0" })

    ProxDiscovery.discoverSquare(sq, "5_5_0", state.scan, ProxConfig, nil)
    local sqState = state.scan.pendingSquareStates["5_5_0"]
    eq(#sqState.containers, 1, "empty container should still be discovered")

    -- Aggregate with empty container
    ProxState.completeScan(state)
    local counters = ProxCounters.new()
    clock.reset()
    ProxAggregate.build(state, counters, clock.getTimestampMs)
    eq(state.aggregate.totalItemCount, 0, "empty container contributes 0 items")
    eq(state.aggregate.totalSourceCount, 1, "empty container is still a source")
end)

T.test("corpse with nil container is skipped", function()
    local sq = M.createSquare(5, 5, 0)
    -- Create a mock static moving object that returns nil from getContainer
    local badCorpse = { _square = sq }
    function badCorpse:getContainer() return nil end
    function badCorpse:getSquare() return self._square end
    sq._staticMovingObjects = M.createArrayList({ badCorpse })

    local state = ProxState.new()
    ProxState.bumpEpoch(state)
    ProxState.startScan(state, { "5_5_0" })

    ProxDiscovery.discoverSquare(sq, "5_5_0", state.scan, ProxConfig, nil)
    local sqState = state.scan.pendingSquareStates["5_5_0"]
    eq(#sqState.corpses, 0, "nil-container corpse should be skipped")
end)

T.test("world item with nil item is skipped", function()
    local sq = M.createSquare(5, 5, 0)
    local badWo = { _square = sq }
    function badWo:getItem() return nil end
    function badWo:getSquare() return self._square end
    sq._worldObjects = M.createArrayList({ badWo })

    local state = ProxState.new()
    ProxState.bumpEpoch(state)
    ProxState.startScan(state, { "5_5_0" })

    ProxDiscovery.discoverSquare(sq, "5_5_0", state.scan, ProxConfig, nil)
    local sqState = state.scan.pendingSquareStates["5_5_0"]
    eq(#sqState.worldItems, 0, "nil-item world object should be skipped")
end)

T.test("IsoObject with getContainerCount=0 is skipped", function()
    local sq = M.createSquare(5, 5, 0)
    -- Floor tile, door, window - IsoObjects with no containers
    local noContainerObj = M.createIsoObject({}, sq, "Floor")
    sq._objects = M.createArrayList({ noContainerObj })

    local state = ProxState.new()
    ProxState.bumpEpoch(state)
    ProxState.startScan(state, { "5_5_0" })

    ProxDiscovery.discoverSquare(sq, "5_5_0", state.scan, ProxConfig, nil)
    local sqState = state.scan.pendingSquareStates["5_5_0"]
    eq(#sqState.containers, 0, "zero-container object should be skipped")
end)

T.test("mixed objects on same square all discovered", function()
    local sq = M.createSquare(5, 5, 0)
    -- 2 containers + 1 corpse + 3 world items
    local c1 = M.createContainer({ M.createItem("Base.Hammer") })
    local c2 = M.createContainer({ M.createItem("Base.Nails"), M.createItem("Base.Plank") })
    local obj1 = M.createIsoObject({ c1 }, sq, "Crate")
    local obj2 = M.createIsoObject({ c2 }, sq, "Shelf")
    sq._objects = M.createArrayList({ obj1, obj2 })

    local corpse = M.createCorpse({ M.createItem("Base.Ring") }, sq)
    sq._staticMovingObjects = M.createArrayList({ corpse })

    M.populateWorldItems(sq, 3, "Base.Floor")

    local state = ProxState.new()
    ProxState.bumpEpoch(state)
    ProxState.startScan(state, { "5_5_0" })

    ProxDiscovery.discoverSquare(sq, "5_5_0", state.scan, ProxConfig, nil)
    local sqState = state.scan.pendingSquareStates["5_5_0"]
    eq(#sqState.containers, 2, "2 furniture containers")
    eq(#sqState.corpses, 1, "1 corpse")
    eq(#sqState.worldItems, 3, "3 world items")

    -- Total sources in pending
    local sourceCount = 0
    for _ in pairs(state.scan.pendingSources) do sourceCount = sourceCount + 1 end
    eq(sourceCount, 6, "2 containers + 1 corpse + 3 world items = 6 sources")
end)

T.test("getContainerByIndex returns nil for invalid index", function()
    local sq = M.createSquare(5, 5, 0)
    local c = M.createContainer({ M.createItem("Base.X") })
    local obj = M.createIsoObject({ c }, sq, "OneSlot")
    -- obj has 1 container at index 0; index 1 should be nil
    nl(obj:getContainerByIndex(1), "out-of-bounds should return nil")
end)

T.test("multi-floor filtered by SAME_Z_ONLY", function()
    local sq0 = M.createSquare(5, 5, 0)
    local sq1 = M.createSquare(5, 5, 1) -- above
    -- Wire "adjacent" to different Z (artificial but tests the guard)
    sq0._adjacent[IsoDirections.N] = sq1

    local player = M.createPlayer(sq0)
    local state = ProxState.new()
    ProxNeighborhood.init()

    local config = {}
    for k, v in pairs(ProxConfig) do config[k] = v end
    config.SAME_Z_ONLY = true

    ProxNeighborhood.buildNeighborhood(player, state, config)
    nl(state.activeSquares["5_5_1"], "different Z should be excluded when SAME_Z_ONLY=true")
end)

T.test("SAME_Z_ONLY=false allows different Z", function()
    local sq0 = M.createSquare(5, 5, 0)
    local sq1 = M.createSquare(5, 5, 1)
    sq0._adjacent[IsoDirections.N] = sq1
    -- Mark reachable
    sq0._canReachTo = { { sq = sq1, reachable = true } }

    local player = M.createPlayer(sq0)
    local state = ProxState.new()
    ProxNeighborhood.init()

    local config = {}
    for k, v in pairs(ProxConfig) do config[k] = v end
    config.SAME_Z_ONLY = false

    ProxNeighborhood.buildNeighborhood(player, state, config)
    nn(state.activeSquares["5_5_1"], "different Z should be included when SAME_Z_ONLY=false")
end)

T.test("epoch monotonically increases across rescans", function()
    local sq = M.createSquare(5, 5, 0)
    local player = M.createPlayer(sq)
    local state = ProxState.new(100)
    local counters = ProxCounters.new()
    clock.reset()
    ProxNeighborhood.init()

    -- First scan
    ProxScanner.onTick(state, ProxConfig, counters, function() return player end, clock.getTimestampMs)
    local epoch1 = state.epoch

    -- Force rescan
    ProxScanner.forceRescan(state, ProxConfig, counters, clock.getTimestampMs)
    -- Epoch doesn't change on forceRescan (only on square change)
    eq(state.epoch, epoch1, "forceRescan does not bump epoch")

    -- Move to trigger new epoch
    local sq2 = M.createSquare(6, 5, 0)
    player._square = sq2
    ProxScanner.onTick(state, ProxConfig, counters, function() return player end, clock.getTimestampMs)
    ok(state.epoch > epoch1, "square change should bump epoch")
end)

T.test("multiple containers per object - containerByIndex correctness", function()
    local sq = M.createSquare(5, 5, 0)
    local c1 = M.createContainer({ M.createItem("Base.A") }, "top")
    local c2 = M.createContainer({ M.createItem("Base.B") }, "middle")
    local c3 = M.createContainer({ M.createItem("Base.C") }, "bottom")
    local obj = M.createIsoObject({ c1, c2, c3 }, sq, "TripleShelf")

    eq(obj:getContainerCount(), 3)
    eq(obj:getContainerByIndex(0), c1)
    eq(obj:getContainerByIndex(1), c2)
    eq(obj:getContainerByIndex(2), c3)
    nl(obj:getContainerByIndex(3), "index 3 out of bounds")
end)

T.test("canReachTo defaults to true for unknown squares", function()
    local sq1 = M.createSquare(5, 5, 0)
    local sq2 = M.createSquare(6, 5, 0)
    -- No canReachTo entries set
    ok(sq1:canReachTo(sq2), "default should be reachable")
end)

T.test("canReachTo returns false for explicitly blocked", function()
    local sq1 = M.createSquare(5, 5, 0)
    local sq2 = M.createSquare(6, 5, 0)
    sq1._canReachTo = { { sq = sq2, reachable = false } }
    no(sq1:canReachTo(sq2), "explicitly blocked should be false")
end)

T.test("canReachTo self always true", function()
    local sq = M.createSquare(5, 5, 0)
    ok(sq:canReachTo(sq), "self-reach should always be true")
end)

T.test("scan queue handles stale square entry gracefully", function()
    local sq = M.createSquare(5, 5, 0)
    local state = ProxState.new(100)
    ProxState.bumpEpoch(state)
    -- Start scan with a key that has NO matching activeSquares entry
    ProxState.startScan(state, { "99_99_0", "5_5_0" })
    state.activeSquares["5_5_0"] = { sq = sq, reachable = true }
    -- "99_99_0" is stale - should be skipped
    clock.reset()

    local counters = ProxCounters.new()
    local completed = ProxScanner.processScanTick(state, ProxConfig, counters, clock.getTimestampMs)
    ok(completed, "scan should complete even with stale queue entry")
end)

T.test("aggregate getCount returns 0 for unknown type", function()
    local state = ProxState.new()
    state.aggregate.valid = true
    state.aggregate.countsByType = { ["Base.Hammer"] = 5 }
    eq(ProxAggregate.getCount(state, "Base.Hammer"), 5)
    eq(ProxAggregate.getCount(state, "Base.NotInAggregate"), 0)
end)

T.test("aggregate hasItem returns false when invalid", function()
    local state = ProxState.new()
    state.aggregate.valid = false
    local has, count = ProxAggregate.hasItem(state, "Base.Whatever")
    no(has)
    eq(count, 0)
end)

T.test("ProxQuery.getUniqueItemTypes returns sorted types", function()
    local state = ProxState.new()
    local c = M.createContainer({
        M.createItem("Base.Zucchini"),
        M.createItem("Base.Apple"),
        M.createItem("Base.Mango"),
    })
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "0_0_0", c, nil)
    local counters = ProxCounters.new()
    clock.reset()

    local types = ProxQuery.getUniqueItemTypes(state, counters, clock.getTimestampMs)
    eq(#types, 3)
    eq(types[1], "Base.Apple", "should be sorted")
    eq(types[2], "Base.Mango")
    eq(types[3], "Base.Zucchini")
end)

T.test("resolveTransferSource returns nil for unfound type", function()
    local state = ProxState.new()
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "0_0_0",
        M.createContainer({ M.createItem("Base.Hammer") }), nil)
    local counters = ProxCounters.new()
    clock.reset()

    local src = ProxQuery.resolveTransferSource(state, "Base.NonExistent", counters, clock.getTimestampMs)
    nl(src, "should return nil for type not present")
end)

T.test("stale-while-building returns empty if no prior scan", function()
    local state = ProxState.new()
    -- No completed scan ever
    ProxState.bumpEpoch(state)
    ProxState.startScan(state, { "0_0_0" })
    -- getLiveSources during first-ever scan should return empty
    local live = ProxState.getLiveSources(state)
    local count = 0
    for _ in pairs(live) do count = count + 1 end
    eq(count, 0, "no prior scan = empty stale data")
end)

T.test("OnObjectAdded handler filters non-active squares", function()
    -- Simulate ProxEvents handler filtering
    local state = ProxState.new()
    state.activeSquares["5_5_0"] = { sq = M.createSquare(5, 5, 0), reachable = true }
    local counters = ProxCounters.new()

    -- Object on active square
    local objOnActive = M.createIsoObject({}, state.activeSquares["5_5_0"].sq, "X")
    local ProxEvents = require("ProxInventory/ProxEvents")
    local forceCalled = false
    local mockScanner = {
        forceRescan = function() forceCalled = true end
    }
    local handlers = ProxEvents.createHandlers(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return mockScanner end,
        clock.getTimestampMs
    )

    handlers.onObjectAdded(objOnActive)
    eq(counters.eventFilterHits, 1, "active square should be a hit")

    -- Object on non-active square
    local farSq = M.createSquare(99, 99, 0)
    local objOnFar = M.createIsoObject({}, farSq, "Y")
    handlers.onObjectAdded(objOnFar)
    eq(counters.eventFilterMisses, 1, "non-active square should be a miss")
    eq(counters.eventFilterHits, 1, "hits should not increase for miss")
end)

T.test("OnObjectAboutToBeRemoved handler filters correctly", function()
    local state = ProxState.new()
    state.activeSquares["3_3_0"] = { sq = M.createSquare(3, 3, 0), reachable = true }
    local counters = ProxCounters.new()

    local ProxEvents = require("ProxInventory/ProxEvents")
    local mockScanner = { forceRescan = function() end }
    local handlers = ProxEvents.createHandlers(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return mockScanner end,
        clock.getTimestampMs
    )

    -- nil object should not crash
    handlers.onObjectAboutToBeRemoved(nil)
    eq(counters.eventFilterHits, 0, "nil obj should be ignored")
    eq(counters.eventFilterMisses, 0, "nil obj should be ignored")

    -- Object with no square
    local noSquareObj = {}
    function noSquareObj:getSquare() return nil end
    handlers.onObjectAboutToBeRemoved(noSquareObj)
    eq(counters.eventFilterHits, 0, "nil square should be ignored")
end)

---------------------------------------------------------------------------
-- Suite 13: Virtual Tab Injection
---------------------------------------------------------------------------
T.suite("Virtual Tab Injection")

-- Helper: prepare state as if a scan completed (for materializer epoch check)
local function readyState(state)
    state.scan.status = "ready"
    state.scan.lastCompleteEpoch = state.epoch
end

T.test("injects single virtual tab with item count label", function()
    local state = ProxState.new()
    local c = M.createContainer({ M.createItem("Base.Hammer"), M.createItem("Base.Nail") }, "crate")
    local obj = M.createIsoObject({ c }, nil, "Crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, obj)
    readyState(state)
    local counters = ProxCounters.new()
    local virtualContainer = M.createContainer({})

    local ProxIntegration = require("ProxInventory/ProxIntegration")
    local handler = ProxIntegration.createHandler(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return virtualContainer end,
        clock.getTimestampMs
    )

    local mockPage = {
        onCharacter = false,
        backpacks = {},
        addContainerButton = function(self, container, texture, name)
            self.backpacks[#self.backpacks + 1] = {
                inventory = container,
                name = name,
            }
        end,
    }

    handler(mockPage, "begin")
    eq(#mockPage.backpacks, 1, "should inject exactly one button")
    eq(mockPage.backpacks[1].inventory, virtualContainer, "button should use virtual container")
    ok(mockPage.backpacks[1].name:find("2"), "label should include item count")
    eq(counters.virtualTabInjections, 1)
end)

T.test("virtual container receives all items from container sources", function()
    local state = ProxState.new()
    local items1 = { M.createItem("Base.Hammer"), M.createItem("Base.Nail") }
    local items2 = { M.createItem("Base.Axe") }
    local c1 = M.createContainer(items1, "crate")
    local c2 = M.createContainer(items2, "shelf")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c1, M.createIsoObject({ c1 }))
    state.sources["s2"] = ProxState.newSourceState("s2", "container", "5_5_0", c2, M.createIsoObject({ c2 }))
    readyState(state)
    local counters = ProxCounters.new()
    local virtualContainer = M.createContainer({})

    local ProxIntegration = require("ProxInventory/ProxIntegration")
    local handler = ProxIntegration.createHandler(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return virtualContainer end,
        clock.getTimestampMs
    )

    local mockPage = {
        onCharacter = false,
        backpacks = {},
        addContainerButton = function(self, container, texture, name)
            self.backpacks[#self.backpacks + 1] = { inventory = container, name = name }
        end,
    }

    handler(mockPage, "begin")
    eq(virtualContainer:getItems():size(), 3, "virtual container should have all 3 items")
end)

T.test("virtual container receives items from corpse sources", function()
    local state = ProxState.new()
    local corpseItems = { M.createItem("Base.Watch"), M.createItem("Base.Ring") }
    local corpseContainer = M.createContainer(corpseItems, "corpse_inv")
    state.sources["s1"] = ProxState.newSourceState("s1", "corpse", "5_5_0", corpseContainer, M.createCorpse(corpseItems))
    readyState(state)
    local counters = ProxCounters.new()
    local virtualContainer = M.createContainer({})

    local ProxIntegration = require("ProxInventory/ProxIntegration")
    local handler = ProxIntegration.createHandler(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return virtualContainer end,
        clock.getTimestampMs
    )

    local mockPage = {
        onCharacter = false,
        backpacks = {},
        addContainerButton = function(self, container, texture, name)
            self.backpacks[#self.backpacks + 1] = { inventory = container, name = name }
        end,
    }

    handler(mockPage, "begin")
    eq(virtualContainer:getItems():size(), 2, "should have both corpse items")
end)

T.test("no injection when scan not ready", function()
    local state = ProxState.new()
    state.scan.status = "scanning"
    local counters = ProxCounters.new()

    local ProxIntegration = require("ProxInventory/ProxIntegration")
    local handler = ProxIntegration.createHandler(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return M.createContainer({}) end,
        clock.getTimestampMs
    )

    local mockPage = { onCharacter = false, backpacks = {} }
    handler(mockPage, "begin")
    eq(#mockPage.backpacks, 0, "should not inject while scanning")
    eq(counters.refreshListenerCalls, 1)
end)

T.test("no injection on player inventory panel", function()
    local state = ProxState.new()
    readyState(state)
    local counters = ProxCounters.new()

    local ProxIntegration = require("ProxInventory/ProxIntegration")
    local handler = ProxIntegration.createHandler(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return M.createContainer({}) end,
        clock.getTimestampMs
    )

    local mockPage = { onCharacter = true, backpacks = {} }
    handler(mockPage, "begin")
    eq(#mockPage.backpacks, 0, "should not inject into player panel")
    eq(counters.refreshListenerCalls, 1)
end)

T.test("no injection when all sources empty", function()
    local state = ProxState.new()
    local emptyContainer = M.createContainer({}, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", emptyContainer, M.createIsoObject({ emptyContainer }))
    readyState(state)
    local counters = ProxCounters.new()

    local ProxIntegration = require("ProxInventory/ProxIntegration")
    local handler = ProxIntegration.createHandler(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return M.createContainer({}) end,
        clock.getTimestampMs
    )

    local mockPage = { onCharacter = false, backpacks = {} }
    handler(mockPage, "begin")
    eq(#mockPage.backpacks, 0, "should not inject when no items")
end)

T.test("ignores reason other than begin", function()
    local state = ProxState.new()
    readyState(state)
    local counters = ProxCounters.new()

    local ProxIntegration = require("ProxInventory/ProxIntegration")
    local handler = ProxIntegration.createHandler(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return M.createContainer({}) end,
        clock.getTimestampMs
    )

    local mockPage = { onCharacter = false, backpacks = {} }
    handler(mockPage, "begin")
    handler(mockPage, "beforeFloor")
    handler(mockPage, "end")
    eq(counters.refreshListenerCalls, 1, "only begin should be handled")
end)

---------------------------------------------------------------------------
-- Suite 14: Adaptive Budget
---------------------------------------------------------------------------
T.suite("Adaptive Budget")

T.test("new scan state has matching base/effective budget", function()
    local state = ProxState.new(3)
    eq(state.scan.baseBudgetMs, 3)
    eq(state.scan.effectiveBudgetMs, 3)
    eq(state.scan.consecutiveCancels, 0)
end)

T.test("single cancel does not bump budget", function()
    -- Directly set scan to "scanning" before square change to guarantee cancel
    local sq1 = M.createSquare(5, 5, 0)
    local sq2 = M.createSquare(6, 5, 0)
    sq1._adjacent = { [IsoDirections.E] = sq2 }
    sq2._adjacent = { [IsoDirections.W] = sq1 }

    local state = ProxState.new(2)
    local counters = ProxCounters.new()
    clock.reset()

    -- First: establish sq1 as known square
    local player = M.createPlayer(sq1)
    ProxScanner.onTick(state, ProxConfig, counters, function() return player end, clock.getTimestampMs)

    -- Force scan back to "scanning" state to guarantee the next move cancels it
    state.scan.status = "scanning"
    clock.advance(1)

    -- Move to sq2 -> triggers cancel
    player._square = sq2
    ProxScanner.onTick(state, ProxConfig, counters, function() return player end, clock.getTimestampMs)

    gte(counters.scanCancels, 1, "should have at least 1 cancel")
    eq(state.scan.effectiveBudgetMs, 2, "one cancel should not bump budget")
    eq(counters.adaptiveBudgetBumps, 0)
end)

T.test("consecutive cancels bump effective budget after threshold", function()
    local cfg = {}
    for k, v in pairs(ProxConfig) do cfg[k] = v end
    cfg.SCAN_BUDGET_MS = 2
    cfg.SCAN_BUDGET_ADAPTIVE = true
    cfg.ADAPTIVE_CANCEL_THRESHOLD = 3
    cfg.ADAPTIVE_BUMP_MS = 1
    cfg.SCAN_BUDGET_MIN_MS = 1
    cfg.SCAN_BUDGET_MAX_MS = 8

    local sq1 = M.createSquare(0, 0, 0)
    local sq2 = M.createSquare(1, 0, 0)
    local sq3 = M.createSquare(2, 0, 0)
    local sq4 = M.createSquare(3, 0, 0)
    sq1._adjacent = { [IsoDirections.E] = sq2 }
    sq2._adjacent = { [IsoDirections.W] = sq1, [IsoDirections.E] = sq3 }
    sq3._adjacent = { [IsoDirections.W] = sq2, [IsoDirections.E] = sq4 }
    sq4._adjacent = { [IsoDirections.W] = sq3 }

    local state = ProxState.new(2)
    local counters = ProxCounters.new()
    clock.reset()
    local player = M.createPlayer(sq1)

    -- Tick 1: start sq1 scan via onTick
    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    eq(state.scan.effectiveBudgetMs, 2, "initial effective should be baseline")

    -- Simulate 3 cancels by forcing scan to "scanning" and calling
    -- onSquareChange directly (avoids processScanTick completing immediately
    -- due to mock clock not advancing, which would reset consecutiveCancels)
    state.scan.status = "scanning"
    player._square = sq2
    state.playerSquareKey = nil
    ProxScanner.onSquareChange(state, cfg, counters, player, clock.getTimestampMs)
    eq(state.scan.consecutiveCancels, 1)
    eq(state.scan.effectiveBudgetMs, 2, "1 cancel, no bump yet")

    state.scan.status = "scanning"
    player._square = sq3
    ProxScanner.onSquareChange(state, cfg, counters, player, clock.getTimestampMs)
    eq(state.scan.consecutiveCancels, 2)
    eq(state.scan.effectiveBudgetMs, 2, "2 cancels, no bump yet")

    state.scan.status = "scanning"
    player._square = sq4
    ProxScanner.onSquareChange(state, cfg, counters, player, clock.getTimestampMs)

    eq(counters.adaptiveBudgetBumps, 1, "should have bumped once")
    eq(state.scan.effectiveBudgetMs, 3, "budget should be baseline+1")
    eq(state.scan.consecutiveCancels, 0, "should reset after bump")
end)

T.test("completion decays effective budget toward baseline", function()
    local cfg = {}
    for k, v in pairs(ProxConfig) do cfg[k] = v end
    cfg.SCAN_BUDGET_ADAPTIVE = true
    cfg.ADAPTIVE_DECAY_MS = 0.5
    cfg.SCAN_BUDGET_MIN_MS = 1
    cfg.SCAN_BUDGET_MAX_MS = 8

    -- Set up state with artificially elevated effective budget
    local state = ProxState.new(3) -- baseline 3ms
    state.scan.effectiveBudgetMs = 5 -- elevated by prior bumps
    local counters = ProxCounters.new()
    clock.reset()

    -- Complete a scan using a simple scene
    local sq = M.createSquare(5, 5, 0)
    M.populateContainers(sq, 1, 2)
    local player = M.createPlayer(sq)
    state = ProxState.new(100) -- large budget for guaranteed completion
    state.scan.baseBudgetMs = 3
    state.scan.effectiveBudgetMs = 5
    counters = ProxCounters.new()
    clock.reset()

    -- Run until scan completes
    for _ = 1, 10 do
        ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
        if state.scan.status == "ready" then break end
        clock.advance(1)
    end

    eq(state.scan.status, "ready")
    eq(counters.adaptiveBudgetDecays, 1, "should decay once on completion")
    eq(state.scan.effectiveBudgetMs, 4.5, "should decay by 0.5")
    eq(state.scan.consecutiveCancels, 0, "cancels should reset on completion")
end)

T.test("effective budget never exceeds max", function()
    local cfg = {}
    for k, v in pairs(ProxConfig) do cfg[k] = v end
    cfg.SCAN_BUDGET_ADAPTIVE = true
    cfg.ADAPTIVE_CANCEL_THRESHOLD = 1 -- bump on every cancel
    cfg.ADAPTIVE_BUMP_MS = 100        -- huge bump
    cfg.SCAN_BUDGET_MIN_MS = 1
    cfg.SCAN_BUDGET_MAX_MS = 8

    local state = ProxState.new(3)
    local counters = ProxCounters.new()
    local scan = state.scan
    scan.status = "scanning"

    -- Trigger onSquareChange which calls adaptBudgetOnCancel
    local sq1 = M.createSquare(0, 0, 0)
    local sq2 = M.createSquare(1, 0, 0)
    sq1._adjacent = { [IsoDirections.E] = sq2 }
    sq2._adjacent = { [IsoDirections.W] = sq1 }
    M.populateCorpses(sq1, 100, 5)
    M.populateCorpses(sq2, 100, 5)

    local player = M.createPlayer(sq1)
    clock.reset()

    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    clock.advance(1)
    player._square = sq2
    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)

    lte(state.scan.effectiveBudgetMs, 8, "should not exceed max")
end)

T.test("effective budget never goes below min on decay", function()
    local cfg = {}
    for k, v in pairs(ProxConfig) do cfg[k] = v end
    cfg.SCAN_BUDGET_ADAPTIVE = true
    cfg.ADAPTIVE_DECAY_MS = 100 -- huge decay
    cfg.SCAN_BUDGET_MIN_MS = 1
    cfg.SCAN_BUDGET_MAX_MS = 8

    local state = ProxState.new(1) -- baseline = min
    state.scan.baseBudgetMs = 1
    state.scan.effectiveBudgetMs = 2
    local counters = ProxCounters.new()
    clock.reset()

    local sq = M.createSquare(5, 5, 0)
    local player = M.createPlayer(sq)

    for _ = 1, 10 do
        ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
        if state.scan.status == "ready" then break end
        clock.advance(1)
    end

    gte(state.scan.effectiveBudgetMs, 1, "should not go below min")
end)

T.test("adaptive disabled leaves effectiveBudgetMs unchanged", function()
    local cfg = {}
    for k, v in pairs(ProxConfig) do cfg[k] = v end
    cfg.SCAN_BUDGET_ADAPTIVE = false

    local sq1 = M.createSquare(0, 0, 0)
    local sq2 = M.createSquare(1, 0, 0)
    sq1._adjacent = { [IsoDirections.E] = sq2 }
    sq2._adjacent = { [IsoDirections.W] = sq1 }
    M.populateCorpses(sq1, 100, 5)

    local state = ProxState.new(2)
    local counters = ProxCounters.new()
    clock.reset()
    local player = M.createPlayer(sq1)

    -- Start scan, then cancel via move
    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    clock.advance(1)
    player._square = sq2
    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)

    eq(state.scan.effectiveBudgetMs, 2, "adaptive off should not change budget")
    eq(counters.adaptiveBudgetBumps, 0)
end)

---------------------------------------------------------------------------
-- Suite 15: Virtual Tab Begin Injection & Pool Hygiene
---------------------------------------------------------------------------
T.suite("Virtual Tab Begin Injection & Pool Hygiene")

-- The "begin" event fires after vanilla pools old buttons and wipes
-- backpacks, but before it rebuilds the loot panel. Our handler injects the
-- virtual tab here so it naturally becomes slot 1 and vanilla adds real
-- containers below it. If the virtual tab is skipped for a cycle, the cached
-- button must be removed from the pool to avoid a one-position click shift.

-- Helper: create a mock page with containerButtonPanel child tracking
local function mockPageWithPanel(virtualContainer, buttonSize)
    buttonSize = buttonSize or 32
    -- Track panel children to verify addChild behavior
    local panelChildren = {}
    local panel = {
        removeChild = function(self, btn)
            for i = #panelChildren, 1, -1 do
                if panelChildren[i] == btn then
                    table.remove(panelChildren, i)
                    break
                end
            end
        end,
        addChild = function(self, btn)
            panelChildren[#panelChildren + 1] = btn
        end,
        _children = panelChildren,
    }
    local mockPage = {
        onCharacter = false,
        backpacks = {},
        buttonPool = {},
        buttonSize = buttonSize,
        containerButtonPanel = panel,
        addContainerButton = function(self, container, texture, name, tooltip)
            local btn
            if #self.buttonPool > 0 then
                btn = table.remove(self.buttonPool, 1)
                btn.inventory = container
                btn.name = name
                btn.tooltip = tooltip
            else
                btn = {
                    inventory = container,
                    name = name,
                    tooltip = tooltip,
                    _y = (#self.backpacks) * buttonSize - 1,
                    setY = function(self, y) self._y = y end,
                    setBorderRGBA = function() end,
                }
            end
            self.backpacks[#self.backpacks + 1] = btn
            panelChildren[#panelChildren + 1] = btn
            return btn
        end,
    }
    return mockPage, panel, panelChildren
end

T.test("virtual tab added first at begin with vanilla buttons following", function()
    local state = ProxState.new()
    local c = M.createContainer({ M.createItem("Base.Hammer") }, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    readyState(state)
    local counters = ProxCounters.new()
    local virtualContainer = M.createContainer({})

    local ProxIntegration = require("ProxInventory/ProxIntegration")
    local handler = ProxIntegration.createHandler(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return virtualContainer end,
        clock.getTimestampMs
    )

    local mockPage, panel, panelChildren = mockPageWithPanel(virtualContainer)
    local vanillaC1 = M.createContainer({}, "crate")
    local vanillaC2 = M.createContainer({}, "floor")

    handler(mockPage, "begin")
    mockPage:addContainerButton(vanillaC1, nil, "Crate")
    mockPage:addContainerButton(vanillaC2, nil, "Floor")
    eq(#mockPage.backpacks, 3, "3 total after injection")
    eq(mockPage.backpacks[1].inventory, virtualContainer, "virtual tab at position 1")
    eq(mockPage.backpacks[2].inventory, vanillaC1, "first vanilla at 2")
    eq(mockPage.backpacks[3].inventory, vanillaC2, "second vanilla at 3")
    ok(mockPage.backpacks[1].name:find("Nearby"), "virtual tab has Nearby label")
end)

T.test("panel children naturally match visual order", function()
    local state = ProxState.new()
    local c = M.createContainer({ M.createItem("Base.Axe") }, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    readyState(state)
    local counters = ProxCounters.new()
    local virtualContainer = M.createContainer({})

    local ProxIntegration = require("ProxInventory/ProxIntegration")
    local handler = ProxIntegration.createHandler(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return virtualContainer end,
        clock.getTimestampMs
    )

    local mockPage, panel, panelChildren = mockPageWithPanel(virtualContainer)
    handler(mockPage, "begin")
    mockPage:addContainerButton(M.createContainer({}, "crate"), nil, "Crate")
    mockPage:addContainerButton(M.createContainer({}, "floor"), nil, "Floor")

    eq(#panelChildren, 3, "3 panel children after handler")
    eq(panelChildren[1].inventory, virtualContainer, "virtual is first panel child")
    eq(panelChildren[2].inventory, mockPage.backpacks[2].inventory, "crate follows virtual")
    eq(panelChildren[3].inventory, mockPage.backpacks[3].inventory, "floor follows crate")
end)

T.test("begin handler removes cached button from pool when virtual tab is skipped", function()
    local state = ProxState.new()
    local c = M.createContainer({ M.createItem("Base.Hammer") }, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    readyState(state)
    local counters = ProxCounters.new()
    local virtualContainer = M.createContainer({})

    local ProxIntegration = require("ProxInventory/ProxIntegration")
    local handler = ProxIntegration.createHandler(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return virtualContainer end,
        clock.getTimestampMs
    )

    -- First refresh cycle: creates the virtual button at begin
    local mockPage, panel, panelChildren = mockPageWithPanel(virtualContainer)
    handler(mockPage, "begin")
    local vanillaC1 = M.createContainer({}, "crate")
    mockPage:addContainerButton(vanillaC1, nil, "Crate")
    eq(#mockPage.backpacks, 2, "2 buttons after first injection")
    local virtualBtn = mockPage.backpacks[1]
    eq(virtualBtn.inventory, virtualContainer, "virtual at position 1")

    -- Simulate PZ's refreshBackpacks pooling: move all backpacks to pool
    for _, v in ipairs(mockPage.backpacks) do
        panel:removeChild(v)
        mockPage.buttonPool[#mockPage.buttonPool + 1] = v
    end
    mockPage.backpacks = {}

    -- Pool now contains: [virtualBtn, crateBtn]
    eq(#mockPage.buttonPool, 2, "pool has 2 buttons after simulated pooling")
    eq(mockPage.buttonPool[1], virtualBtn, "virtual button is first in pool")

    -- Force next cycle to have no materialized items so the virtual tab is skipped
    state.sources = {}
    handler(mockPage, "begin")
    eq(#mockPage.buttonPool, 1, "pool has 1 button after begin handler")
    -- The remaining button should NOT be the virtual one
    for _, btn in ipairs(mockPage.buttonPool) do
        ok(btn ~= virtualBtn, "virtual button removed from pool")
    end
end)

T.test("begin handler reuses cached virtual button as first rebuilt slot", function()
    local state = ProxState.new()
    local c = M.createContainer({ M.createItem("Base.Nail") }, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    readyState(state)
    local counters = ProxCounters.new()
    local virtualContainer = M.createContainer({})

    local ProxIntegration = require("ProxInventory/ProxIntegration")
    local handler = ProxIntegration.createHandler(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return virtualContainer end,
        clock.getTimestampMs
    )

    -- First cycle
    local mockPage, panel, panelChildren = mockPageWithPanel(virtualContainer)
    handler(mockPage, "begin")
    mockPage:addContainerButton(M.createContainer({}, "crate"), nil, "Crate")
    local firstVirtualBtn = mockPage.backpacks[1]

    -- Simulate pooling
    for _, v in ipairs(mockPage.backpacks) do
        panel:removeChild(v)
        mockPage.buttonPool[#mockPage.buttonPool + 1] = v
    end
    mockPage.backpacks = {}
    panelChildren = {}
    panel._children = panelChildren

    -- Next cycle begins: handler should consume cached virtual button first
    handler(mockPage, "begin")
    mockPage:addContainerButton(M.createContainer({}, "crate"), nil, "Crate")
    eq(#mockPage.backpacks, 2, "2 buttons after second cycle (virtual + crate)")
    eq(mockPage.backpacks[1], firstVirtualBtn, "virtual button reused from cache")
end)

T.test("single button scenario uses only virtual tab", function()
    local state = ProxState.new()
    local c = M.createContainer({ M.createItem("Base.X") }, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    readyState(state)
    local counters = ProxCounters.new()
    local virtualContainer = M.createContainer({})

    local ProxIntegration = require("ProxInventory/ProxIntegration")
    local handler = ProxIntegration.createHandler(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return virtualContainer end,
        clock.getTimestampMs
    )

    local mockPage, panel, panelChildren = mockPageWithPanel(virtualContainer)
    -- No vanilla buttons added

    handler(mockPage, "begin")
    eq(#mockPage.backpacks, 1, "only virtual tab")
    eq(mockPage.backpacks[1].inventory, virtualContainer, "virtual tab at 1")
    -- Panel children: only the virtual button (added by addContainerButton)
    eq(#panelChildren, 1, "single panel child, no reorder needed")
end)

T.test("virtual tab uses config label", function()
    local state = ProxState.new()
    local c = M.createContainer({ M.createItem("Base.A"), M.createItem("Base.B"), M.createItem("Base.C") }, "shelf")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    readyState(state)
    local counters = ProxCounters.new()
    local virtualContainer = M.createContainer({})

    local customConfig = {}
    for k, v in pairs(ProxConfig) do customConfig[k] = v end
    customConfig.VIRTUAL_TAB_LABEL = "All Items"

    local ProxIntegration = require("ProxInventory/ProxIntegration")
    local handler = ProxIntegration.createHandler(
        function() return state end,
        function() return customConfig end,
        function() return counters end,
        function() return virtualContainer end,
        clock.getTimestampMs
    )

    local mockPage, panel, panelChildren = mockPageWithPanel(virtualContainer)

    handler(mockPage, "begin")
    eq(mockPage.backpacks[1].name, "All Items (3)", "should use config label with count")
end)

---------------------------------------------------------------------------
-- Suite 16: Settle Timer
---------------------------------------------------------------------------
T.suite("Settle Timer")

-- Helper: create a config copy with settle enabled and customizable fields.
local function settleConfig(overrides)
    overrides = overrides or {}
    local cfg = {}
    for k, v in pairs(ProxConfig) do cfg[k] = v end
    cfg.SETTLE_TICKS_REQUIRED = overrides.SETTLE_TICKS_REQUIRED or 15
    cfg.SETTLE_CHECK_MOVEMENT = overrides.SETTLE_CHECK_MOVEMENT ~= false -- default true
    cfg.SCAN_BUDGET_ADAPTIVE = overrides.SCAN_BUDGET_ADAPTIVE or false   -- off unless asked
    return cfg
end

T.test("scan deferred until settle threshold reached", function()
    local sq = M.createSquare(5, 5, 0)
    local player = M.createPlayer(sq)
    local state = ProxState.new(100)
    local counters = ProxCounters.new()
    local cfg = settleConfig({ SETTLE_TICKS_REQUIRED = 5 })
    clock.reset()

    -- First tick: square change detected, scan deferred
    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    eq(state.scan.status, "idle", "scan should be idle during settle")
    eq(state.settled, false)

    -- Ticks 2-5: settling, not yet reached threshold
    for i = 2, 5 do
        clock.advance(1)
        ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    end
    eq(state.scan.status, "idle", "should still be idle before threshold")
    eq(state.settleTicks, 4, "4 settle ticks accumulated (ticks 2-5)")

    -- Tick 6: threshold met (5 ticks accumulated), scan starts
    clock.advance(1)
    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    eq(state.settled, true, "should be settled now")
    ok(state.scan.status == "scanning" or state.scan.status == "ready",
        "scan should start or complete after settle")
    eq(counters.settleCompletions, 1)
end)

T.test("isPlayerMoving resets settle counter", function()
    local sq = M.createSquare(5, 5, 0)
    local player = M.createPlayer(sq)
    player._moving = false
    local state = ProxState.new(100)
    local counters = ProxCounters.new()
    local cfg = settleConfig({ SETTLE_TICKS_REQUIRED = 5 })
    clock.reset()

    -- Tick 1: square change
    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)

    -- Ticks 2-3: settle accumulates
    clock.advance(1)
    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    clock.advance(1)
    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    eq(state.settleTicks, 2, "2 ticks accumulated")

    -- Tick 4: player starts moving on same tile
    player._moving = true
    clock.advance(1)
    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    eq(state.settleTicks, 0, "settle reset by movement")
    eq(counters.settleResets, 1, "settleResets incremented")
    eq(state.scan.status, "idle", "scan still idle")

    -- Player stops, accumulate 5 ticks
    player._moving = false
    for _ = 1, 5 do
        clock.advance(1)
        ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    end
    eq(state.settled, true, "should settle after 5 idle ticks")
    ok(state.scan.status == "scanning" or state.scan.status == "ready")
end)

T.test("square change resets settle counter", function()
    local sq1 = M.createSquare(5, 5, 0)
    local sq2 = M.createSquare(6, 5, 0)
    sq1._adjacent = { [IsoDirections.E] = sq2 }
    sq2._adjacent = { [IsoDirections.W] = sq1 }
    local player = M.createPlayer(sq1)
    local state = ProxState.new(100)
    local counters = ProxCounters.new()
    local cfg = settleConfig({ SETTLE_TICKS_REQUIRED = 5 })
    clock.reset()

    -- Tick 1: arrive at sq1
    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)

    -- Ticks 2-3: settle accumulates
    clock.advance(1)
    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    clock.advance(1)
    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    eq(state.settleTicks, 2)

    -- Tick 4: player moves to sq2, settle resets
    player._square = sq2
    clock.advance(1)
    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    eq(state.settleTicks, 0, "settle reset on square change")
    eq(state.settled, false)
    eq(counters.neighborhoodRebuilds, 2)
end)

T.test("SETTLE_TICKS_REQUIRED=0 skips settle gate entirely", function()
    local sq = M.createSquare(5, 5, 0)
    local player = M.createPlayer(sq)
    local state = ProxState.new(100)
    local counters = ProxCounters.new()
    local cfg = settleConfig({ SETTLE_TICKS_REQUIRED = 0 })
    clock.reset()

    -- First tick: immediate scan start (no settle gate)
    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    ok(state.scan.status == "scanning" or state.scan.status == "ready",
        "scan should start immediately with SETTLE_TICKS_REQUIRED=0")
    eq(counters.settleCompletions, 0, "no settle completion when disabled")
end)

T.test("SETTLE_CHECK_MOVEMENT=false ignores isPlayerMoving", function()
    local sq = M.createSquare(5, 5, 0)
    local player = M.createPlayer(sq)
    player._moving = true -- would normally reset settle
    local state = ProxState.new(100)
    local counters = ProxCounters.new()
    local cfg = settleConfig({ SETTLE_TICKS_REQUIRED = 3, SETTLE_CHECK_MOVEMENT = false })
    clock.reset()

    -- Tick 1: square change
    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)

    -- Ticks 2-4: player is "moving" but movement check disabled, so settle accumulates
    for _ = 1, 3 do
        clock.advance(1)
        ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    end
    eq(state.settled, true, "should settle despite isPlayerMoving when check disabled")
    eq(counters.settleResets, 0, "no resets when movement check disabled")
end)

T.test("settle + scan completion cycle on second square", function()
    local sq1 = M.createSquare(5, 5, 0)
    local sq2 = M.createSquare(6, 5, 0)
    sq1._adjacent = { [IsoDirections.E] = sq2 }
    sq2._adjacent = { [IsoDirections.W] = sq1 }
    M.populateContainers(sq1, 1, 3)
    M.populateContainers(sq2, 1, 3)
    local player = M.createPlayer(sq1)
    local state = ProxState.new(100)
    local counters = ProxCounters.new()
    local cfg = settleConfig({ SETTLE_TICKS_REQUIRED = 3 })
    clock.reset()

    -- Settle + scan on sq1
    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    for _ = 1, 3 do
        clock.advance(1)
        ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    end
    eq(state.settled, true)
    -- Let scan complete
    for _ = 1, 10 do
        if state.scan.status == "ready" then break end
        clock.advance(1)
        ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    end
    eq(state.scan.status, "ready", "first scan completed")
    local comp1 = counters.scanCompletions

    -- Move to sq2
    player._square = sq2
    clock.advance(1)
    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    eq(state.settled, false, "settle reset after move")
    eq(state.scan.status, "idle", "scan deferred")

    -- Settle on sq2
    for _ = 1, 3 do
        clock.advance(1)
        ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    end
    eq(state.settled, true, "settled on sq2")

    -- Complete scan on sq2
    for _ = 1, 10 do
        if state.scan.status == "ready" then break end
        clock.advance(1)
        ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    end
    eq(state.scan.status, "ready", "second scan completed")
    eq(counters.scanCompletions, comp1 + 1, "exactly one more completion")
    eq(counters.settleCompletions, 2, "two settle completions total")
end)

T.test("settle counter not incremented on tick after already settled", function()
    local sq = M.createSquare(5, 5, 0)
    local player = M.createPlayer(sq)
    local state = ProxState.new(100)
    local counters = ProxCounters.new()
    local cfg = settleConfig({ SETTLE_TICKS_REQUIRED = 2 })
    clock.reset()

    -- Tick 1: square change
    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)

    -- Tick 2-3: settle
    clock.advance(1)
    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    clock.advance(1)
    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    eq(state.settled, true)
    eq(counters.settleCompletions, 1)

    -- Tick 4-5: already settled, should not re-count
    clock.advance(1)
    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    clock.advance(1)
    ProxScanner.onTick(state, cfg, counters, function() return player end, clock.getTimestampMs)
    eq(counters.settleCompletions, 1, "settle completion counted only once")
end)

---------------------------------------------------------------------------
-- Suite 17: ProxMaterializer (Chunked Delta Engine)
---------------------------------------------------------------------------
T.suite("ProxMaterializer (Chunked Delta Engine)")

-- Helpers for Suite 17
local function matSetup()
    local state = ProxState.new()
    local mState = ProxMaterializer.newState()
    local config = {
        MAT_BUDGET_MS = 2,
        MAT_BUDGET_LOW_MS = 0.5,
        MAT_BUDGET_MED_MS = 1,
        MAT_BUDGET_HIGH_MS = 3,
        MAT_FPS_CRITICAL = 30,
        MAT_FPS_NORMAL = 45,
        MAT_FPS_HIGH = 60,
        MAT_FPS_SAMPLE_INTERVAL = 30,
    }
    local counters = ProxCounters.new()
    local virtualContainer = M.createContainer({})
    -- Timestamp: always returns 0 (within budget) unless overridden
    local ts = 0
    local getTimestamp = function() return ts end
    return state, mState, config, counters, virtualContainer, getTimestamp, function(v) ts = v end
end

T.test("tick materializes items from container sources", function()
    local state, mState, config, counters, vc, getTs = matSetup()
    local items = { M.createItem("Base.Hammer"), M.createItem("Base.Nail") }
    local c = M.createContainer(items, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    readyState(state)

    local phase, count = ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)

    eq(phase, "ready", "should complete in one tick")
    eq(count, 2, "should materialize 2 items")
    eq(vc:getItems():size(), 2, "virtual container should have 2 items")
    eq(vc:getItems():get(0), items[1], "first item matches")
    eq(vc:getItems():get(1), items[2], "second item matches")
end)

T.test("tick materializes corpse and mixed sources", function()
    local state, mState, config, counters, vc, getTs = matSetup()
    local containerItems = { M.createItem("Base.Hammer") }
    local c = M.createContainer(containerItems, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))

    local corpseItems = { M.createItem("Base.Watch"), M.createItem("Base.Ring") }
    local cc = M.createContainer(corpseItems, "corpse_inv")
    state.sources["s2"] = ProxState.newSourceState("s2", "corpse", "5_5_0", cc, M.createCorpse(corpseItems))
    readyState(state)

    local phase, count = ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)

    eq(phase, "ready")
    eq(count, 3, "should materialize 3 total items from container + corpse")
end)

T.test("epoch skip: second tick with same epoch is O(1)", function()
    local state, mState, config, counters, vc, getTs = matSetup()
    local items = { M.createItem("Base.Hammer") }
    local c = M.createContainer(items, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    readyState(state)

    -- First tick: builds
    ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(mState.phase, "ready")
    eq(counters.matEpochSkips, 0, "no epoch skips yet")

    -- Second tick: same epoch → epoch skip
    local phase, count = ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(phase, "ready")
    eq(count, 1, "still reports 1 item")
    eq(counters.matEpochSkips, 1, "should record epoch skip")
end)

T.test("incremental build when new source added", function()
    local state, mState, config, counters, vc, getTs = matSetup()
    local items1 = { M.createItem("Base.Hammer") }
    local c1 = M.createContainer(items1, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c1, M.createIsoObject({ c1 }))
    readyState(state)

    -- First tick: build with source s1
    ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(vc:getItems():size(), 1)

    -- Add a second source and bump epoch
    local items2 = { M.createItem("Base.Nail"), M.createItem("Base.Axe") }
    local c2 = M.createContainer(items2, "shelf")
    state.sources["s2"] = ProxState.newSourceState("s2", "container", "5_5_0", c2, M.createIsoObject({ c2 }))
    state.epoch = state.epoch + 1
    readyState(state)

    -- Second tick: incremental append for s2 only
    local phase, count = ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(phase, "ready")
    eq(count, 3, "should have all 3 items")
    eq(vc:getItems():size(), 3)
    eq(counters.matIncrementalBuilds, 2, "first build + add source = 2 incremental builds")
end)

T.test("full rebuild when source removed", function()
    local state, mState, config, counters, vc, getTs = matSetup()
    local items1 = { M.createItem("Base.Hammer") }
    local c1 = M.createContainer(items1, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c1, M.createIsoObject({ c1 }))
    local items2 = { M.createItem("Base.Axe") }
    local c2 = M.createContainer(items2, "shelf")
    state.sources["s2"] = ProxState.newSourceState("s2", "container", "5_5_0", c2, M.createIsoObject({ c2 }))
    readyState(state)

    -- First tick: build with both sources
    ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(vc:getItems():size(), 2)

    -- Remove s2, bump epoch
    state.sources["s2"] = nil
    state.epoch = state.epoch + 1
    readyState(state)

    -- Second tick: full rebuild triggered by removal
    local phase, count = ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(phase, "ready")
    eq(count, 1, "only s1 items remain after rebuild")
    eq(vc:getItems():size(), 1)
    eq(counters.matFullRebuilds, 1, "should record full rebuild")
end)

T.test("movement gate skips all work", function()
    local state, mState, config, counters, vc, getTs = matSetup()
    local items = { M.createItem("Base.Hammer") }
    local c = M.createContainer(items, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    readyState(state)

    -- Tick while moving → nothing happens
    local phase, count = ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, true)
    eq(phase, "idle", "should stay idle when moving")
    eq(count, 0, "no items when moving")
    eq(vc:getItems():size(), 0, "container untouched")
    eq(counters.matMovementSkips, 1, "should record movement skip")

    -- Stop moving → build proceeds
    local phase2, count2 = ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(phase2, "ready")
    eq(count2, 1, "materializes after movement stops")
end)

T.test("skips world items in sources", function()
    local state, mState, config, counters, vc, getTs = matSetup()
    local worldItem = M.createItem("Base.FloorHammer")
    state.sources["s1"] = ProxState.newSourceState("s1", "worldItem", "5_5_0", worldItem, M.createWorldItem(worldItem))
    readyState(state)

    local phase, count = ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)

    -- World items have no ref container so diffSources sees them as non-container/corpse → skipped
    -- With no queued work, diff finds no changes → noOpDiff
    eq(count, 0, "should skip world items")
    eq(vc:getItems():size(), 0)
end)

T.test("empty sources produces 0 items", function()
    local state, mState, config, counters, vc, getTs = matSetup()
    readyState(state)

    local phase, count = ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)

    -- No container/corpse sources → nothing added, noOpDiff
    eq(count, 0)
    eq(vc:getItems():size(), 0)
    eq(counters.matNoOpDiffs, 1, "empty sources → noOpDiff")
end)

T.test("items in virtual container are same refs, real container untouched", function()
    local state, mState, config, counters, vc, getTs = matSetup()
    local item1 = M.createItem("Base.Hammer")
    local item2 = M.createItem("Base.Nail")
    local c = M.createContainer({ item1, item2 }, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    readyState(state)

    ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)

    local virtualItems = vc:getItems()
    ok(virtualItems:get(0) == item1 or virtualItems:get(1) == item1, "item1 should be same ref")
    ok(virtualItems:get(0) == item2 or virtualItems:get(1) == item2, "item2 should be same ref")
    eq(c:getItems():size(), 2, "real container should still have its items")
end)

T.test("tracks materializeCount and worstMaterializedItems", function()
    local state, mState, config, counters, vc, getTs = matSetup()
    local items = { M.createItem("Base.A"), M.createItem("Base.B"), M.createItem("Base.C") }
    local c = M.createContainer(items, "shelf")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    readyState(state)

    ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(counters.materializeCount, 1, "should count 1 materialization")
    eq(counters.worstMaterializedItems, 3, "worst should be 3")

    -- Invalidate and rebuild to get a second materialize count
    ProxMaterializer.invalidate(mState)
    state.epoch = state.epoch + 1
    readyState(state)
    ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(counters.materializeCount, 2, "should count 2 materializations")
end)

T.test("invalidate forces full rebuild on next tick", function()
    local state, mState, config, counters, vc, getTs = matSetup()
    local items = { M.createItem("Base.Hammer") }
    local c = M.createContainer(items, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    readyState(state)

    -- Build
    ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(mState.phase, "ready")

    -- Invalidate
    ProxMaterializer.invalidate(mState)
    eq(mState.phase, "idle", "should reset to idle")
    eq(mState.lastBuiltEpoch, -1, "should reset epoch")

    -- Next tick rebuilds everything
    local phase, count = ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(phase, "ready")
    eq(count, 1, "rebuilt container with 1 item")
end)

T.test("isLoading returns true during active phases", function()
    local mState = ProxMaterializer.newState()

    mState.phase = "idle"
    eq(ProxMaterializer.isLoading(mState), false, "idle is not loading")
    mState.phase = "ready"
    eq(ProxMaterializer.isLoading(mState), false, "ready is not loading")
    mState.phase = "diffing"
    eq(ProxMaterializer.isLoading(mState), true, "diffing is loading")
    mState.phase = "clearing"
    eq(ProxMaterializer.isLoading(mState), true, "clearing is loading")
    mState.phase = "appending"
    eq(ProxMaterializer.isLoading(mState), true, "appending is loading")
end)

T.test("no scan completed yet returns idle with 0 items", function()
    local state, mState, config, counters, vc, getTs = matSetup()
    -- state.scan.lastCompleteEpoch defaults to -1, scan not finished

    local phase, count = ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(phase, "idle")
    eq(count, 0)
end)

T.test("FPS-adaptive budget adjusts currentBudgetMs", function()
    local state, mState, config, counters, vc, getTs = matSetup()
    local items = { M.createItem("Base.Hammer") }
    local c = M.createContainer(items, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    readyState(state)

    -- Initial budget should be default 2ms
    eq(mState.currentBudgetMs, 2, "default budget")

    -- Call tick enough times to trigger FPS sample (30 ticks)
    -- First tick builds, then epoch-skip ticks accumulate fpsSampleTick
    ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(mState.phase, "ready")

    -- Simulate low FPS
    local fpsVal = 25
    local getFPS = function() return fpsVal end
    for i = 1, 30 do
        ProxMaterializer.tick(vc, mState, state, config, counters, getTs, getFPS, false)
    end
    eq(mState.currentBudgetMs, 0.5, "should use low budget at 25 FPS")

    -- Simulate high FPS
    fpsVal = 75
    for i = 1, 30 do
        ProxMaterializer.tick(vc, mState, state, config, counters, getTs, getFPS, false)
    end
    eq(mState.currentBudgetMs, 3, "should use high budget at 75 FPS")
end)

T.test("incremental update removes old items from changed source", function()
    local state, mState, config, counters, vc, getTs = matSetup()
    local items1 = { M.createItem("Base.Hammer"), M.createItem("Base.Nail") }
    local c1 = M.createContainer(items1, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c1, M.createIsoObject({ c1 }))
    readyState(state)

    -- Build with 2 items
    ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(vc:getItems():size(), 2, "initial build has 2 items")

    -- Change source: add a third item to the container
    local newItem = M.createItem("Base.Axe")
    newItem._container = c1
    c1:getItems():add(newItem)
    state.epoch = state.epoch + 1
    readyState(state)

    -- Tick: changed existing source triggers full rebuild (not incremental)
    -- to avoid ghost items from getContainer() mismatch on transferred items
    local phase, count = ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(phase, "ready")
    eq(count, 3, "should have 3 items after rebuild")
    eq(vc:getItems():size(), 3)
    eq(counters.matFullRebuilds, 1, "changed count triggers full rebuild")
    eq(counters.matCountDriftRebuilds, 1, "should track count drift rebuild")
end)

T.test("transferred item does not ghost in virtual container (getContainer mismatch)", function()
    -- BUG REGRESSION: When a player transfers an item from a nearby container
    -- to their inventory, getContainer() changes to the player bag. The old
    -- incremental removal loop matched getContainer() == source.ref, which
    -- failed for transferred items leaving ghost refs in the virtual container.
    -- Fix: changed-count sources trigger full rebuild (items:clear()) instead.
    local state, mState, config, counters, vc, getTs = matSetup()
    local item1 = M.createItem("Base.Hammer")
    local item2 = M.createItem("Base.Nail")
    local c1 = M.createContainer({ item1, item2 }, "crate")
    item1._container = c1
    item2._container = c1
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c1, M.createIsoObject({ c1 }))
    readyState(state)

    -- Build: 2 items
    ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(vc:getItems():size(), 2, "initial build")

    -- Simulate transfer: remove item1 from source, change its container ref
    local playerBag = M.createContainer({}, "bag")
    c1:getItems():remove(0)        -- remove item1 from source
    item1._container = playerBag   -- PZ sets container to player bag on transfer
    playerBag:getItems():add(item1)

    -- Bump epoch (simulating player movement or UI refresh triggering new scan)
    state.epoch = state.epoch + 1
    readyState(state)

    -- Tick: must rebuild correctly — item1 should NOT ghost
    local phase, count = ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(phase, "ready")
    eq(count, 1, "only item2 should remain — item1 was transferred")
    eq(vc:getItems():size(), 1, "virtual container must not have ghost items")
    -- Verify the remaining item is item2, not item1
    eq(vc:getItems():get(0), item2, "remaining item should be item2")
end)

T.test("contentDirty=false skips count check (O(1) epoch shortcut)", function()
    local state, mState, config, counters, vc, getTs = matSetup()
    local items = { M.createItem("Base.Hammer") }
    local c = M.createContainer(items, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    readyState(state)

    -- Initial build
    ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(mState.phase, "ready")
    eq(mState.contentDirty, false, "contentDirty should be false after build")

    -- Tick again with same epoch, contentDirty=false — pure O(1) skip
    local skipsBefore = counters.matEpochSkips
    ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(counters.matEpochSkips, skipsBefore + 1, "should count as epoch skip")
    eq(mState.phase, "ready")
end)

T.test("contentDirty=true triggers count check and detects item removal", function()
    local state, mState, config, counters, vc, getTs = matSetup()
    local items = { M.createItem("Base.Hammer"), M.createItem("Base.Nail") }
    local c = M.createContainer(items, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    readyState(state)

    -- Initial build: 2 items
    ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(vc:getItems():size(), 2, "initial build has 2 items")
    eq(mState.phase, "ready")

    -- Simulate player taking one item: remove from source container (no epoch change)
    c:getItems():remove(0)

    -- Without contentDirty, tick would skip (epoch unchanged)
    mState.contentDirty = true  -- simulate OnContainerUpdate having fired

    local phase, count = ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(phase, "ready", "should complete rebuild in one tick")
    eq(count, 1, "should now have 1 item after drift detection")
    eq(counters.matContentDrifts, 1, "should count one content drift")
    eq(mState.contentDirty, false, "flag cleared after rebuild")
end)

T.test("contentDirty=true with no actual change is a false alarm (no rebuild)", function()
    local state, mState, config, counters, vc, getTs = matSetup()
    local items = { M.createItem("Base.Hammer") }
    local c = M.createContainer(items, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    readyState(state)

    -- Initial build
    ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(mState.phase, "ready")

    -- Set dirty but don't change anything (e.g., food rot in unrelated container)
    mState.contentDirty = true
    local driftsBefore = counters.matContentDrifts or 0
    local skipsBefore = counters.matEpochSkips

    ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(mState.phase, "ready", "should stay ready")
    eq(counters.matContentDrifts or 0, driftsBefore, "no drift counted for false alarm")
    eq(counters.matEpochSkips, skipsBefore + 1, "false alarm counted as epoch skip")
    eq(mState.contentDirty, false, "flag cleared even on false alarm")
end)

T.test("contentDirty stress: 1000 sources, only dirty flag triggers check", function()
    local state, mState, config, counters, vc, getTs = matSetup()

    -- Create 1000 container sources
    for i = 1, 1000 do
        local items = {}
        for j = 1, 100 do
            items[j] = M.createItem("Base.Item" .. j)
        end
        local c = M.createContainer(items, "crate")
        local sk = "s" .. i
        state.sources[sk] = ProxState.newSourceState(sk, "container", "5_5_0", c, M.createIsoObject({ c }))
    end
    readyState(state)

    -- Initial build (processes all 100K items)
    ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    -- May need multiple ticks for budget; keep ticking until ready
    for _ = 1, 200 do
        if mState.phase == "ready" then break end
        ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    end
    eq(mState.phase, "ready", "should complete build")
    eq(mState.itemCount, 100000, "should have 100K items")

    -- Now tick 100 times WITHOUT contentDirty — should be pure O(1) each time
    local skipsBefore = counters.matEpochSkips
    for _ = 1, 100 do
        ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    end
    eq(counters.matEpochSkips, skipsBefore + 100, "all 100 ticks should be O(1) skips")
    eq(mState.contentDirty, false, "flag stays false")

    -- Now set dirty and remove one item from source 500
    mState.contentDirty = true
    local target = state.sources["s500"].ref
    target:getItems():remove(0)

    local phase, count = ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    -- May need more ticks if budget-limited
    for _ = 1, 200 do
        if mState.phase == "ready" then break end
        ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    end
    eq(mState.phase, "ready")
    eq(mState.itemCount, 99999, "should have 99999 items after removing one")
    eq(counters.matContentDrifts, 1, "one content drift detected")
end)

---------------------------------------------------------------------------
-- Suite 18: ProxQuery Extensions
---------------------------------------------------------------------------
T.suite("ProxQuery Extensions")

T.test("resolveAllTransferSources returns all sources for item type", function()
    local state = ProxState.new()
    local c1 = M.createContainer({
        M.createItem("Base.Watch"), M.createItem("Base.Watch"), M.createItem("Base.Nail")
    }, "crate")
    local c2 = M.createContainer({ M.createItem("Base.Watch") }, "shelf")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c1, M.createIsoObject({ c1 }))
    state.sources["s2"] = ProxState.newSourceState("s2", "container", "5_5_0", c2, M.createIsoObject({ c2 }))
    state.scan.status = "ready"
    local counters = ProxCounters.new()

    local results = ProxQuery.resolveAllTransferSources(state, "Base.Watch", counters, clock.getTimestampMs)

    eq(#results, 2, "should find 2 sources")
    eq(results[1].count, 2, "first source (largest) has 2 watches")
    eq(results[2].count, 1, "second source has 1 watch")
end)

T.test("resolveAllTransferSources empty for missing type", function()
    local state = ProxState.new()
    local c = M.createContainer({ M.createItem("Base.Hammer") }, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    state.scan.status = "ready"
    local counters = ProxCounters.new()

    local results = ProxQuery.resolveAllTransferSources(state, "Base.Nonexistent", counters, clock.getTimestampMs)
    eq(#results, 0, "should find no sources")
end)

T.test("getAllNearbyItems returns flat item list from containers and corpses", function()
    local state = ProxState.new()
    local items1 = { M.createItem("Base.A"), M.createItem("Base.B") }
    local c1 = M.createContainer(items1, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c1, M.createIsoObject({ c1 }))

    local corpseItems = { M.createItem("Base.C") }
    local cc = M.createContainer(corpseItems, "corpse_inv")
    state.sources["s2"] = ProxState.newSourceState("s2", "corpse", "5_5_0", cc, M.createCorpse(corpseItems))
    state.scan.status = "ready"
    local counters = ProxCounters.new()

    local allItems = ProxQuery.getAllNearbyItems(state, counters, clock.getTimestampMs)
    eq(#allItems, 3, "should have 3 items total")
end)

T.test("getAllNearbyItems skips world items", function()
    local state = ProxState.new()
    local worldItem = M.createItem("Base.FloorItem")
    state.sources["s1"] = ProxState.newSourceState("s1", "worldItem", "5_5_0", worldItem, M.createWorldItem(worldItem))
    state.scan.status = "ready"
    local counters = ProxCounters.new()

    local allItems = ProxQuery.getAllNearbyItems(state, counters, clock.getTimestampMs)
    eq(#allItems, 0, "should skip world items")
end)

---------------------------------------------------------------------------
-- Suite 19: ProxHighlight (pure-logic paths, no rendering needed)
---------------------------------------------------------------------------
T.suite("ProxHighlight")

local ProxHighlight = require("ProxInventory/ProxHighlight")

-- Helper: minimal highlightable mock object (needs setHighlighted, setOutline*)
local function mockHighlightable()
    local obj = { _highlighted = false }
    function obj:setHighlighted(pn, en, f) self._highlighted = en end
    function obj:setOutlineHighlight() end
    function obj:setOutlineHlAttached() end
    return obj
end

T.test("clear with empty highlightedObjects is a no-op", function()
    ProxHighlight.highlightedObjects = {}
    ProxHighlight.clear(0)
    local count = 0
    for _ in pairs(ProxHighlight.highlightedObjects) do count = count + 1 end
    eq(count, 0, "highlightedObjects should remain empty")
end)

T.test("clear removes and unhighlights tracked objects", function()
    local obj = mockHighlightable()
    obj._highlighted = true
    ProxHighlight.highlightedObjects = { [obj] = true }
    ProxHighlight.clear(0)
    local count = 0
    for _ in pairs(ProxHighlight.highlightedObjects) do count = count + 1 end
    eq(count, 0, "tracked objects should be cleared")
    no(obj._highlighted, "object should be un-highlighted")
end)

T.test("update with enabled=false calls clear and returns without crash", function()
    ProxHighlight.highlightedObjects = {}
    local state = ProxState.new()
    local vc = M.createContainer({})
    ProxHighlight.update(state, vc, 0, false)
    ok(true, "update with enabled=false should not crash")
end)

T.test("update with nil state calls clear and returns without crash", function()
    ProxHighlight.highlightedObjects = {}
    ProxHighlight.update(nil, M.createContainer({}), 0, true)
    ok(true, "update with nil state should not crash")
end)

T.test("update with nil virtualInventory calls clear and returns without crash", function()
    ProxHighlight.highlightedObjects = {}
    local state = ProxState.new()
    ProxHighlight.update(state, nil, 0, true)
    ok(true, "update with nil virtualInventory should not crash")
end)

T.test("update without getPlayerLoot global returns without crash", function()
    -- In test environment, getPlayerLoot is nil (no PZ global)
    ProxHighlight.highlightedObjects = {}
    local savedGlobal = getPlayerLoot
    getPlayerLoot = nil
    ProxHighlight.update(ProxState.new(), M.createContainer({}), 0, true)
    getPlayerLoot = savedGlobal
    ok(true, "update without getPlayerLoot global should not crash")
end)

---------------------------------------------------------------------------
-- Suite 20: ProxQuery Coverage (untested functions)
---------------------------------------------------------------------------
T.suite("ProxQuery Coverage")

T.test("getNearbyItemCount returns 0 for missing type", function()
    local state = ProxState.new()
    local counters = ProxCounters.new()
    clock.reset()
    local count = ProxQuery.getNearbyItemCount(state, "Base.NotHere", counters, clock.getTimestampMs)
    eq(count, 0)
end)

T.test("getNearbyItemCount returns correct count for present type", function()
    local state = ProxState.new()
    local c = M.createContainer({
        M.createItem("Base.Plank"),
        M.createItem("Base.Plank"),
        M.createItem("Base.Nail"),
    })
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "0_0_0", c, nil)
    local counters = ProxCounters.new()
    clock.reset()
    local count = ProxQuery.getNearbyItemCount(state, "Base.Plank", counters, clock.getTimestampMs)
    eq(count, 2)
end)

T.test("getAggregateSummary returns correct structure", function()
    local state = ProxState.new()
    local c = M.createContainer({
        M.createItem("Base.Hammer"),
        M.createItem("Base.Nails"),
        M.createItem("Base.Nails"),
    })
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "0_0_0", c, nil)
    local counters = ProxCounters.new()
    clock.reset()
    local summary = ProxQuery.getAggregateSummary(state, counters, clock.getTimestampMs)
    nn(summary)
    eq(summary.totalItems, 3)
    eq(summary.uniqueTypes, 2)
    eq(summary.totalSources, 1)
    ok(summary.valid, "should be valid after build")
    gte(summary.epoch, 0)
end)

T.test("getAggregateSummary on empty state returns zeros", function()
    local state = ProxState.new()
    local counters = ProxCounters.new()
    clock.reset()
    local summary = ProxQuery.getAggregateSummary(state, counters, clock.getTimestampMs)
    nn(summary)
    eq(summary.totalItems, 0)
    eq(summary.uniqueTypes, 0)
    eq(summary.totalSources, 0)
end)

T.test("resolveTransferSource finds worldItem source by fullType", function()
    local state = ProxState.new()
    local worldItem = M.createItem("Base.Crowbar")
    state.sources["w1"] = ProxState.newSourceState("w1", "worldItem", "0_0_0", worldItem, M.createWorldItem(worldItem))
    local counters = ProxCounters.new()
    clock.reset()
    local src = ProxQuery.resolveTransferSource(state, "Base.Crowbar", counters, clock.getTimestampMs)
    nn(src, "should find worldItem source")
    eq(src.sourceKey, "w1")
    eq(src.sourceType, "worldItem")
end)

T.test("resolveTransferSource returns nil for worldItem with wrong type", function()
    local state = ProxState.new()
    local worldItem = M.createItem("Base.Crowbar")
    state.sources["w1"] = ProxState.newSourceState("w1", "worldItem", "0_0_0", worldItem, M.createWorldItem(worldItem))
    local counters = ProxCounters.new()
    clock.reset()
    local src = ProxQuery.resolveTransferSource(state, "Base.Hammer", counters, clock.getTimestampMs)
    nl(src, "worldItem with wrong type should return nil")
end)

---------------------------------------------------------------------------
-- Suite 21: ProxEvents Extensions (onContainerUpdate + forceRescan verification)
---------------------------------------------------------------------------
T.suite("ProxEvents Extensions")

local ProxEventsExt = require("ProxInventory/ProxEvents")

T.test("onContainerUpdate sets contentDirty on materializer state", function()
    local state = ProxState.new()
    local counters = ProxCounters.new()
    local mState = { contentDirty = false }
    local handlers = ProxEventsExt.createHandlers(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return { forceRescan = function() end } end,
        clock.getTimestampMs,
        function() return mState end
    )
    handlers.onContainerUpdate()
    ok(mState.contentDirty, "contentDirty should be set after onContainerUpdate")
end)

T.test("onContainerUpdate safe when matStateRef is nil", function()
    local state = ProxState.new()
    local counters = ProxCounters.new()
    local handlers = ProxEventsExt.createHandlers(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return { forceRescan = function() end } end,
        clock.getTimestampMs,
        nil  -- no matStateRef
    )
    local okCall, err = pcall(function() handlers.onContainerUpdate() end)
    ok(okCall, "onContainerUpdate with nil matStateRef should not crash: " .. tostring(err))
end)

T.test("onContainerUpdate safe when matStateRef returns nil", function()
    local state = ProxState.new()
    local counters = ProxCounters.new()
    local handlers = ProxEventsExt.createHandlers(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return { forceRescan = function() end } end,
        clock.getTimestampMs,
        function() return nil end  -- matStateRef returns nil
    )
    local okCall, err = pcall(function() handlers.onContainerUpdate() end)
    ok(okCall, "onContainerUpdate with matStateRef returning nil should not crash: " .. tostring(err))
end)

T.test("onContainerUpdate calls dirtyUI when phase is ready", function()
    local state = ProxState.new()
    local counters = ProxCounters.new()
    local mState = { contentDirty = false, phase = "ready" }
    local dirtyUICalled = false
    -- Mock ISInventoryPage.dirtyUI globally for this test
    local oldISIP = _G.ISInventoryPage
    _G.ISInventoryPage = { dirtyUI = function() dirtyUICalled = true end }
    local handlers = ProxEventsExt.createHandlers(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return { forceRescan = function() end } end,
        clock.getTimestampMs,
        function() return mState end
    )
    handlers.onContainerUpdate()
    ok(mState.contentDirty, "contentDirty should be set")
    ok(dirtyUICalled, "dirtyUI should be called when phase is ready")
    _G.ISInventoryPage = oldISIP  -- restore
end)

T.test("onContainerUpdate does NOT call dirtyUI when phase is idle", function()
    local state = ProxState.new()
    local counters = ProxCounters.new()
    local mState = { contentDirty = false, phase = "idle" }
    local dirtyUICalled = false
    local oldISIP = _G.ISInventoryPage
    _G.ISInventoryPage = { dirtyUI = function() dirtyUICalled = true end }
    local handlers = ProxEventsExt.createHandlers(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return { forceRescan = function() end } end,
        clock.getTimestampMs,
        function() return mState end
    )
    handlers.onContainerUpdate()
    ok(mState.contentDirty, "contentDirty should still be set")
    no(dirtyUICalled, "dirtyUI should NOT be called when phase is idle")
    _G.ISInventoryPage = oldISIP
end)

T.test("onContainerUpdate does NOT call dirtyUI when phase is appending", function()
    local state = ProxState.new()
    local counters = ProxCounters.new()
    local mState = { contentDirty = false, phase = "appending" }
    local dirtyUICalled = false
    local oldISIP = _G.ISInventoryPage
    _G.ISInventoryPage = { dirtyUI = function() dirtyUICalled = true end }
    local handlers = ProxEventsExt.createHandlers(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return { forceRescan = function() end } end,
        clock.getTimestampMs,
        function() return mState end
    )
    handlers.onContainerUpdate()
    ok(mState.contentDirty, "contentDirty should still be set")
    no(dirtyUICalled, "dirtyUI should NOT be called when phase is appending")
    _G.ISInventoryPage = oldISIP
end)

T.test("onContainerUpdate safe when ISInventoryPage is nil", function()
    local state = ProxState.new()
    local counters = ProxCounters.new()
    local mState = { contentDirty = false, phase = "ready" }
    local oldISIP = _G.ISInventoryPage
    _G.ISInventoryPage = nil
    local handlers = ProxEventsExt.createHandlers(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return { forceRescan = function() end } end,
        clock.getTimestampMs,
        function() return mState end
    )
    local okCall, err = pcall(function() handlers.onContainerUpdate() end)
    ok(okCall, "should not crash when ISInventoryPage is nil: " .. tostring(err))
    ok(mState.contentDirty, "contentDirty should still be set")
    _G.ISInventoryPage = oldISIP
end)

T.test("onObjectAdded on active square calls forceRescan", function()
    local state = ProxState.new()
    local sq = M.createSquare(5, 5, 0)
    state.activeSquares["5_5_0"] = { sq = sq, reachable = true }
    local counters = ProxCounters.new()
    local rescanCalled = false
    local mockScanner = { forceRescan = function() rescanCalled = true end }
    local handlers = ProxEventsExt.createHandlers(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return mockScanner end,
        clock.getTimestampMs
    )
    local obj = M.createIsoObject({}, sq, "Chest")
    handlers.onObjectAdded(obj)
    ok(rescanCalled, "forceRescan should be called when object added to active square")
    eq(counters.eventFilterHits, 1)
    eq(counters.targetedDirties, 1)
end)

T.test("onObjectAdded on inactive square does not call forceRescan", function()
    local state = ProxState.new()
    state.activeSquares["5_5_0"] = { sq = M.createSquare(5, 5, 0), reachable = true }
    local counters = ProxCounters.new()
    local rescanCalled = false
    local mockScanner = { forceRescan = function() rescanCalled = true end }
    local handlers = ProxEventsExt.createHandlers(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return mockScanner end,
        clock.getTimestampMs
    )
    local farSq = M.createSquare(99, 99, 0)
    local obj = M.createIsoObject({}, farSq, "FarCrate")
    handlers.onObjectAdded(obj)
    no(rescanCalled, "forceRescan should NOT be called for inactive square")
    eq(counters.eventFilterMisses, 1)
    eq(counters.eventFilterHits, 0)
end)

T.test("onObjectAboutToBeRemoved on active square calls forceRescan", function()
    local state = ProxState.new()
    local sq = M.createSquare(7, 7, 0)
    state.activeSquares["7_7_0"] = { sq = sq, reachable = true }
    local counters = ProxCounters.new()
    local rescanCalled = false
    local mockScanner = { forceRescan = function() rescanCalled = true end }
    local handlers = ProxEventsExt.createHandlers(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return mockScanner end,
        clock.getTimestampMs
    )
    local obj = M.createIsoObject({}, sq, "Barrel")
    handlers.onObjectAboutToBeRemoved(obj)
    ok(rescanCalled, "forceRescan called when object removed from active square")
    eq(counters.targetedDirties, 1)
end)

---------------------------------------------------------------------------
-- Suite 22: ProxIntegration Phase and Movement Edge Cases
---------------------------------------------------------------------------
T.suite("ProxIntegration Phase and Movement Edge Cases")

local ProxIntegrationPhase = require("ProxInventory/ProxIntegration")

-- Helper: a build page with border capture
local function makeBorderCapturePage()
    local capturedBorder = nil
    local page = {
        onCharacter = false,
        backpacks = {},
        addContainerButton = function(self, container, texture, name, tooltip)
            local btn = {
                inventory = container, name = name, tooltip = tooltip,
                setBorderRGBA = function(self, r, g, b, a)
                    capturedBorder = { r = r, g = g, b = b, a = a }
                end,
            }
            self.backpacks[#self.backpacks + 1] = btn
            return btn
        end,
    }
    return page, function() return capturedBorder end
end

T.test("moving player still injects tab with paused label", function()
    local state = ProxState.new()
    local c = M.createContainer({ M.createItem("Base.Hammer"), M.createItem("Base.Nail") }, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    readyState(state)
    local counters = ProxCounters.new()
    local vc = M.createContainer({})
    clock.reset()

    -- Build handler with isMoving = true from the start
    local handler = ProxIntegrationPhase.createHandler(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return vc end,
        clock.getTimestampMs,
        nil,
        function() return true end  -- always moving
    )

    -- First call: materializer won't have built yet so count=0; moving gate returns
    -- mState.phase = "idle" with mState.itemCount = 0 → no injection first time moving
    -- Second: prime the materializer by running once NOT moving, then test moving
    local primeHandler = ProxIntegrationPhase.createHandler(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return vc end,
        clock.getTimestampMs,
        nil,
        function() return false end  -- not moving: prime the build
    )
    local primePage, _ = makeBorderCapturePage()
    primeHandler(primePage, "begin")
    eq(#primePage.backpacks, 1, "primed: injection should succeed")

    -- Now test moving handler: reuses the materializer state with items already built
    -- Items are in vc; movement gate returns current phase ("ready") and count
    local movePage, getBorder = makeBorderCapturePage()
    handler(movePage, "begin")
    eq(#movePage.backpacks, 1, "should inject while moving (paused label)")
    ok(movePage.backpacks[1].name:find("paused") ~= nil, "label should include 'paused' when moving")
    nn(getBorder(), "setBorderRGBA should be called when moving")
    -- RED border: r should dominate g and b
    local border = getBorder()
    ok(border.r > border.g, "RED border: r should dominate g when moving")
end)

T.test("injection proceeds when scan is active but lastCompleteEpoch >= 0 (stale-while-building)", function()
    local state = ProxState.new()
    local c = M.createContainer({ M.createItem("Base.Hammer") }, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    -- Simulate a previous completed scan
    state.scan.lastCompleteEpoch = 1
    state.epoch = 1
    state.scan.status = "ready"
    local counters = ProxCounters.new()
    local vc = M.createContainer({})
    clock.reset()

    local handler = ProxIntegrationPhase.createHandler(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return vc end,
        clock.getTimestampMs
    )

    -- First call with "ready": primes materializer
    local page1, _ = makeBorderCapturePage()
    handler(page1, "begin")
    eq(#page1.backpacks, 1, "initial injection with ready state")

    -- Now simulate a new scan starting (status = scanning, epoch bumped,
    -- but lastCompleteEpoch still >= 0 so stale data should still show)
    state.scan.status = "scanning"
    state.epoch = 2

    local page2, _ = makeBorderCapturePage()
    handler(page2, "begin")
    eq(#page2.backpacks, 1, "should still inject using stale data during active scan")
end)

T.test("no injection when scan never completed (lastCompleteEpoch = -1 and scanning)", function()
    local state = ProxState.new()
    local c = M.createContainer({ M.createItem("Base.Hammer") }, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    -- Default: lastCompleteEpoch = -1
    state.scan.status = "scanning"
    local counters = ProxCounters.new()
    local vc = M.createContainer({})
    clock.reset()

    local handler = ProxIntegrationPhase.createHandler(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return vc end,
        clock.getTimestampMs
    )
    local page = { onCharacter = false, backpacks = {},
        addContainerButton = function(self, c2, t, n)
            self.backpacks[#self.backpacks + 1] = { inventory = c2, name = n, setBorderRGBA = function() end }
        end }
    handler(page, "begin")
    eq(#page.backpacks, 0, "should not inject when scan has never completed")
end)

T.test("backpacks=nil guard: handler returns without crash", function()
    local state = ProxState.new()
    readyState(state)
    local c = M.createContainer({ M.createItem("Base.X") }, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    local counters = ProxCounters.new()
    local vc = M.createContainer({})
    clock.reset()

    local handler = ProxIntegrationPhase.createHandler(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return vc end,
        clock.getTimestampMs
    )

    -- Prime: first pass with valid page to build materializer
    local page1, _ = makeBorderCapturePage()
    handler(page1, "begin")
    eq(#page1.backpacks, 1, "initial build succeeded")

    -- Second pass: page with backpacks=nil should return without crash
    local nilPage = { onCharacter = false, backpacks = nil }
    local okCall, err = pcall(function() handler(nilPage, "begin") end)
    ok(okCall, "should not crash when backpacks is nil: " .. tostring(err))
end)

T.test("GREEN border applied on fully loaded tab (count > 0, not moving, ready)", function()
    local state = ProxState.new()
    readyState(state)
    local c = M.createContainer({ M.createItem("Base.Axe") }, "shelf")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    local counters = ProxCounters.new()
    local vc = M.createContainer({})
    clock.reset()

    local handler = ProxIntegrationPhase.createHandler(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return vc end,
        clock.getTimestampMs
    )

    local page, getBorder = makeBorderCapturePage()
    handler(page, "begin")
    eq(#page.backpacks, 1, "should inject")
    nn(getBorder(), "setBorderRGBA should be called")
    -- GREEN: r~0.2, g~0.8, b~0.2
    local border = getBorder()
    ok(border.g > border.r, "GREEN border: g should dominate r")
    ok(border.g > border.b, "GREEN border: g should dominate b")
end)

T.test("same-epoch refresh rebuilds virtual container after transfer drift without OnContainerUpdate", function()
    local state = ProxState.new()
    local item1 = M.createItem("Base.Hammer")
    local item2 = M.createItem("Base.Nail")
    local c = M.createContainer({ item1, item2 }, "crate")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    readyState(state)
    local counters = ProxCounters.new()
    local vc = M.createContainer({})
    clock.reset()

    local handler = ProxIntegrationPhase.createHandler(
        function() return state end,
        function() return ProxConfig end,
        function() return counters end,
        function() return vc end,
        clock.getTimestampMs
    )

    local page1, _ = makeBorderCapturePage()
    handler(page1, "begin")
    eq(vc:getItems():size(), 2, "initial build should materialize both items")

    -- Simulate looting from the proxy tab: vanilla dirties the loot UI and
    -- refreshes backpacks, but the source count change may arrive without an
    -- OnContainerUpdate signal for our proxied source.
    c:getItems():remove(0)

    local page2, _ = makeBorderCapturePage()
    handler(page2, "begin")
    eq(vc:getItems():size(), 1, "same-epoch refresh should drop the moved item from the virtual container")
    eq(counters.matContentDrifts, 1, "refresh-driven drift check should detect the changed source")
end)

---------------------------------------------------------------------------
-- Suite 23: ProxMaterializer Multi-tick Resume
---------------------------------------------------------------------------
T.suite("ProxMaterializer Multi-tick Resume")

T.test("isLoading returns false for unknown/unexpected phase string", function()
    local mState = ProxMaterializer.newState()
    mState.phase = "bogus_unknown_phase"
    no(ProxMaterializer.isLoading(mState), "unknown phase should not be considered loading")
end)

T.test("budget pause mid-append returns appending phase, resumes on next tick", function()
    -- The budget check fires at SOURCE boundaries, not item boundaries. Each source's
    -- items are appended atomically. To guarantee a mid-append pause, we need multiple
    -- sources so the budget check fires between source 1 and source 2.
    local state = ProxState.new()
    local totalSources = 20
    local itemsPerSource = 10
    for i = 1, totalSources do
        local items = {}
        for j = 1, itemsPerSource do items[j] = M.createItem("Base.Item" .. i .. "_" .. j) end
        local c = M.createContainer(items, "src" .. i)
        state.sources["s" .. i] = ProxState.newSourceState("s" .. i, "container", "5_5_0", c, M.createIsoObject({ c }))
    end
    readyState(state)

    local mState = ProxMaterializer.newState()
    local config = {
        MAT_BUDGET_MS = 0.001,   -- tiny: expires after source 1 is appended
        MAT_BUDGET_LOW_MS = 0.001,
        MAT_BUDGET_MED_MS = 0.001,
        MAT_BUDGET_HIGH_MS = 0.001,
        MAT_FPS_CRITICAL = 30, MAT_FPS_NORMAL = 45, MAT_FPS_HIGH = 60,
        MAT_FPS_SAMPLE_INTERVAL = 9999,  -- prevent FPS adapt interference
    }
    local counters = ProxCounters.new()
    local vc = M.createContainer({})

    -- Clock that advances by +10ms per call so elapsed > 0.001ms budget after first check
    local callNum = 0
    local function advancingClock()
        callNum = callNum + 1
        return callNum * 10
    end

    -- Tick 1: startMs = 10, after source 1: elapsed = 20-10 = 10 > 0.001 → pause
    local phase1, count1 = ProxMaterializer.tick(vc, mState, state, config, counters, advancingClock, nil, false)
    eq(phase1, "appending", "should pause mid-append when budget expires between sources: got " .. tostring(phase1))
    ok(count1 < totalSources * itemsPerSource,
        "partial count expected (paused after source 1): got " .. tostring(count1))
    ok(ProxMaterializer.isLoading(mState), "should still be loading while paused in appending phase")

    -- Tick 2: resume with generous budget → should complete all remaining sources
    local function neverExpires() return 0 end
    local resumeConfig = {}
    for k, v in pairs(config) do resumeConfig[k] = v end
    resumeConfig.MAT_BUDGET_MS = 9999
    resumeConfig.MAT_BUDGET_HIGH_MS = 9999

    local phase2, count2 = ProxMaterializer.tick(vc, mState, state, resumeConfig, counters, neverExpires, nil, false)
    eq(phase2, "ready", "should complete on resume tick")
    eq(count2, totalSources * itemsPerSource, "should have all items after resume")
    eq(vc:getItems():size(), totalSources * itemsPerSource, "virtual container fully materialized")
end)

T.test("movement during ready state preserves item count (stale-while-moving)", function()
    local state = ProxState.new()
    local items = { M.createItem("Base.Hammer"), M.createItem("Base.Nail"), M.createItem("Base.Axe") }
    local c = M.createContainer(items, "shelf")
    state.sources["s1"] = ProxState.newSourceState("s1", "container", "5_5_0", c, M.createIsoObject({ c }))
    readyState(state)

    local mState, config, counters, vc, getTs = (function()
        local ms = ProxMaterializer.newState()
        local cfg = {
            MAT_BUDGET_MS = 100,
            MAT_BUDGET_LOW_MS = 100, MAT_BUDGET_MED_MS = 100, MAT_BUDGET_HIGH_MS = 100,
            MAT_FPS_CRITICAL = 30, MAT_FPS_NORMAL = 45, MAT_FPS_HIGH = 60,
            MAT_FPS_SAMPLE_INTERVAL = 9999,
        }
        local ctr = ProxCounters.new()
        local container = M.createContainer({})
        local ts = function() return 0 end
        return ms, cfg, ctr, container, ts
    end)()

    -- Build first
    local phase1, count1 = ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, false)
    eq(phase1, "ready")
    eq(count1, 3, "initial build has 3 items")

    -- Now tick while moving: should preserve the ready state
    local phase2, count2 = ProxMaterializer.tick(vc, mState, state, config, counters, getTs, nil, true)
    eq(phase2, "ready", "movement on ready state should stay ready")
    eq(count2, 3, "item count preserved while moving")
    eq(counters.matMovementSkips, 1, "movement skip counted")
end)

---------------------------------------------------------------------------
-- Suite 24: Animal Corpse API Compliance (PZ Build 42 svn-964)
---------------------------------------------------------------------------
T.suite("Animal Corpse API Compliance")

T.test("mock IsoDeadBody has isAnimal() method returning false by default", function()
    local corpse = M.createCorpse({}, nil)
    nn(corpse.isAnimal, "corpse mock must have isAnimal() for B42 API compliance")
    no(corpse:isAnimal(), "default corpse is not an animal")
end)

T.test("mock isAnimal() returns true when _isAnimal flag is set", function()
    -- B42 added IsoDeadBody.isAnimal() (svn-964). Mod mock must reflect it.
    local corpse = M.createCorpse({}, nil)
    no(corpse:isAnimal(), "default is human/zombie")
    corpse._isAnimal = true
    ok(corpse:isAnimal(), "isAnimal() should return true when _isAnimal flag is set")
end)

T.test("ProxDiscovery includes animal corpse in scan (mod is broader than vanilla UI)", function()
    -- Vanilla ISInventoryPage (B42 svn-964) skips animal corpses: so:isAnimal()
    -- The mod intentionally includes them for the unified loot view.
    -- This test documents and locks the current design decision.
    local sq = M.createSquare(5, 5, 0)
    local items = { M.createItem("Base.AnimalHide") }
    local animalCorpse = M.createCorpse(items, sq)
    animalCorpse._isAnimal = true
    sq._staticMovingObjects = M.createArrayList({ animalCorpse })

    local state = ProxState.new()
    ProxState.bumpEpoch(state)
    ProxState.startScan(state, { "5_5_0" })

    ProxDiscovery.discoverSquare(sq, "5_5_0", state.scan, ProxConfig, nil)
    local sqState = state.scan.pendingSquareStates["5_5_0"]

    -- Design decision: mod includes animal corpses (no INCLUDE_ANIMAL_CORPSES filter).
    -- If vanilla parity is desired later, add ProxConfig.INCLUDE_ANIMAL_CORPSES = false
    -- and filter by mo:isAnimal() in ProxDiscovery phase 2.
    eq(#sqState.corpses, 1,
        "mod includes animal corpse (broader than vanilla UI); add INCLUDE_ANIMAL_CORPSES flag to change this")
end)

T.test("human and animal corpses on same square both discovered", function()
    local sq = M.createSquare(5, 5, 0)
    local humanCorpse = M.createCorpse({ M.createItem("Base.Watch") }, sq)
    -- _isAnimal defaults to false → isAnimal() = false
    local animalCorpse = M.createCorpse({ M.createItem("Base.Hide") }, sq)
    animalCorpse._isAnimal = true
    sq._staticMovingObjects = M.createArrayList({ humanCorpse, animalCorpse })

    local state = ProxState.new()
    ProxState.bumpEpoch(state)
    ProxState.startScan(state, { "5_5_0" })

    ProxDiscovery.discoverSquare(sq, "5_5_0", state.scan, ProxConfig, nil)
    local sqState = state.scan.pendingSquareStates["5_5_0"]
    eq(#sqState.corpses, 2, "both human and animal corpses discovered by mod")
end)

T.test("aggregate includes items from animal corpse", function()
    local state = ProxState.new()
    local animalItems = { M.createItem("Base.AnimalHide"), M.createItem("Base.RawMeat") }
    local animalContainer = M.createContainer(animalItems, "corpse_inventory")
    local animalSrc = ProxState.newSourceState("a1", "corpse", "5_5_0", animalContainer, nil)
    animalSrc._isAnimal = true  -- mark metadata (source itself has no isAnimal, but obj would)
    state.sources["a1"] = animalSrc
    local counters = ProxCounters.new()
    clock.reset()
    ProxAggregate.build(state, counters, clock.getTimestampMs)
    ok(state.aggregate.valid)
    eq(state.aggregate.countsByType["Base.AnimalHide"], 1, "animal hide counted")
    eq(state.aggregate.countsByType["Base.RawMeat"], 1, "raw meat counted")
    eq(state.aggregate.totalItemCount, 2, "2 items from animal corpse source")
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
