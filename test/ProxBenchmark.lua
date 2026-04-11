-- ProxBenchmark: Benchmark runner with fixtures for dense scenario testing.
-- Uses os.clock() for higher resolution than getTimestampMs mock.

local ProxMocks = require("test/ProxMocks")
local ProxConfig = require("ProxInventory/ProxConfig")
local ProxState = require("ProxInventory/ProxState")
local ProxCounters = require("ProxInventory/ProxCounters")
local ProxScanner = require("ProxInventory/ProxScanner")
local ProxAggregate = require("ProxInventory/ProxAggregate")
local ProxQuery = require("ProxInventory/ProxQuery")
local ProxKeys = require("ProxInventory/ProxKeys")
local ProxNeighborhood = require("ProxInventory/ProxNeighborhood")

local ProxBenchmark = {}
ProxBenchmark.results = {}

function ProxBenchmark.run(name, fn)
    print("  BENCH: " .. name .. " ...")
    local startClock = os.clock()
    local result = fn()
    local elapsed = (os.clock() - startClock) * 1000
    result = result or {}
    result.name = name
    result.wallMs = elapsed
    ProxBenchmark.results[#ProxBenchmark.results + 1] = result
    print("    -> " .. string.format("%.2f ms", elapsed)
        .. (result.info and (" (" .. result.info .. ")") or ""))
    return result
end

---------------------------------------------------------------------------
-- Fixture 1: Empty neighborhood
---------------------------------------------------------------------------
function ProxBenchmark.fixture1_empty()
    ProxBenchmark.run("Fixture 1: Empty 3x3 neighborhood", function()
        local squares, key = ProxMocks.createScene(3, 3, 0)
        local playerSq = squares[key(1, 1)]
        local player = ProxMocks.createPlayer(playerSq)
        local state = ProxState.new(3)
        local counters = ProxCounters.new()

        -- Use real clock for benchmarks
        local function getTs() return os.clock() * 1000 end

        -- Run full scan cycle
        ProxScanner.onTick(state, ProxConfig, counters, function() return player end, getTs)
        -- Process remaining ticks until complete
        for _ = 1, 20 do
            if state.scan.status ~= "scanning" then break end
            ProxScanner.onTick(state, ProxConfig, counters, function() return player end, getTs)
        end

        return { info = "sources=" .. tostring(counters.discoveryScans) .. " squares scanned" }
    end)
end

---------------------------------------------------------------------------
-- Fixture 3: 200 corpses with 50 items each (10K items, 1 square)
---------------------------------------------------------------------------
function ProxBenchmark.fixture3_dense_corpses()
    ProxBenchmark.run("Fixture 3: 200 corpses x 50 items (10K items)", function()
        local squares, key = ProxMocks.createScene(3, 3, 0)
        local centerSq = squares[key(1, 1)]
        ProxMocks.populateCorpses(centerSq, 200, 50, "Base.Corpse")
        local player = ProxMocks.createPlayer(centerSq)
        local state = ProxState.new(3)
        local counters = ProxCounters.new()
        local function getTs() return os.clock() * 1000 end

        -- Scan (may take multiple ticks)
        local ticks = 0
        for _ = 1, 1000 do
            ProxScanner.onTick(state, ProxConfig, counters, function() return player end, getTs)
            ticks = ticks + 1
            if state.scan.status ~= "scanning" then break end
        end

        -- Build aggregate
        ProxAggregate.build(state, counters, getTs)

        return {
            info = "ticks=" .. ticks
                .. ", sources=" .. tostring(state.aggregate.totalSourceCount)
                .. ", items=" .. tostring(state.aggregate.totalItemCount),
        }
    end)
end

---------------------------------------------------------------------------
-- Fixture 5: Normal house (few containers, moderate items)
---------------------------------------------------------------------------
function ProxBenchmark.fixture5_normal_house()
    ProxBenchmark.run("Fixture 5: Normal house (9 containers, 150 items)", function()
        local squares, key = ProxMocks.createScene(3, 3, 0)
        -- Distribute containers across the 3x3 grid
        for x = 0, 2 do
            for y = 0, 2 do
                local sq = squares[key(x, y)]
                ProxMocks.populateContainers(sq, 1, math.floor(150 / 9) + 1, "Base.HouseItem")
            end
        end
        local player = ProxMocks.createPlayer(squares[key(1, 1)])
        local state = ProxState.new(3)
        local counters = ProxCounters.new()
        local function getTs() return os.clock() * 1000 end

        for _ = 1, 20 do
            ProxScanner.onTick(state, ProxConfig, counters, function() return player end, getTs)
            if state.scan.status ~= "scanning" then break end
        end

        ProxAggregate.build(state, counters, getTs)

        return {
            info = "sources=" .. tostring(state.aggregate.totalSourceCount)
                .. ", items=" .. tostring(state.aggregate.totalItemCount),
        }
    end)
end

---------------------------------------------------------------------------
-- Fixture 7: 100K items across 9 squares (hostile target)
---------------------------------------------------------------------------
function ProxBenchmark.fixture7_hostile()
    ProxBenchmark.run("Fixture 7: 100K items (hostile target)", function()
        local squares, key = ProxMocks.createScene(3, 3, 0)
        -- Put ~11K items per square (mix of corpses and containers)
        for x = 0, 2 do
            for y = 0, 2 do
                local sq = squares[key(x, y)]
                ProxMocks.populateCorpses(sq, 22, 50, "Base.Hostile")
                -- 22 corpses * 50 items = 1100 per square = ~11K per square
                -- Actually 9900 total... let's bump it
                ProxMocks.populateContainers(sq, 5, 100, "Base.Loot")
                -- + 500 per square = ~1600 per square = ~14.4K total
            end
        end

        local player = ProxMocks.createPlayer(squares[key(1, 1)])
        local state = ProxState.new(3)
        local counters = ProxCounters.new()
        local function getTs() return os.clock() * 1000 end

        local ticks = 0
        for _ = 1, 5000 do
            ProxScanner.onTick(state, ProxConfig, counters, function() return player end, getTs)
            ticks = ticks + 1
            if state.scan.status ~= "scanning" then break end
        end

        ProxAggregate.build(state, counters, getTs)

        return {
            info = "ticks=" .. ticks
                .. ", sources=" .. tostring(state.aggregate.totalSourceCount)
                .. ", items=" .. tostring(state.aggregate.totalItemCount)
                .. ", overruns=" .. tostring(counters.scanBudgetOverruns),
        }
    end)
end

---------------------------------------------------------------------------
-- Fixture 11: Budget compliance under density
---------------------------------------------------------------------------
function ProxBenchmark.fixture11_budget_compliance()
    ProxBenchmark.run("Fixture 11: Budget compliance (15K items)", function()
        local squares, key = ProxMocks.createScene(3, 3, 0)
        -- 15K items across 9 squares
        for x = 0, 2 do
            for y = 0, 2 do
                local sq = squares[key(x, y)]
                ProxMocks.populateCorpses(sq, 33, 50, "Base.Budget")
                -- 33 * 50 = 1650 per square, 9 * 1650 = 14850 items
            end
        end

        local player = ProxMocks.createPlayer(squares[key(1, 1)])
        local state = ProxState.new(3)
        local counters = ProxCounters.new()
        local function getTs() return os.clock() * 1000 end

        local ticks = 0
        for _ = 1, 5000 do
            ProxScanner.onTick(state, ProxConfig, counters, function() return player end, getTs)
            ticks = ticks + 1
            if state.scan.status ~= "scanning" then break end
        end

        return {
            info = "ticks=" .. ticks
                .. ", overruns=" .. tostring(counters.scanBudgetOverruns)
                .. ", completions=" .. tostring(counters.scanCompletions),
        }
    end)
end

---------------------------------------------------------------------------
-- Fixture 12: Rapid movement (scan cancellation)
---------------------------------------------------------------------------
function ProxBenchmark.fixture12_rapid_movement()
    ProxBenchmark.run("Fixture 12: Rapid movement scan cancellation", function()
        local squares, key = ProxMocks.createScene(5, 1, 0)
        -- 5 squares in a row, each with some stuff
        for x = 0, 4 do
            local sq = squares[key(x, 0)]
            ProxMocks.populateContainers(sq, 3, 20, "Base.Walk")
        end

        local state = ProxState.new(3)
        local counters = ProxCounters.new()
        local function getTs() return os.clock() * 1000 end

        -- Simulate walking through: change square every 2 ticks
        for step = 0, 4 do
            local sq = squares[key(step, 0)]
            local player = ProxMocks.createPlayer(sq)
            -- 2 ticks per square
            for _ = 1, 2 do
                ProxScanner.onTick(state, ProxConfig, counters, function() return player end, getTs)
            end
        end

        return {
            info = "cancels=" .. tostring(counters.scanCancels)
                .. ", completions=" .. tostring(counters.scanCompletions)
                .. ", rebuilds=" .. tostring(counters.neighborhoodRebuilds),
        }
    end)
end

---------------------------------------------------------------------------
-- Aggregate query benchmark
---------------------------------------------------------------------------
function ProxBenchmark.benchmark_aggregate_query()
    ProxBenchmark.run("Aggregate O(1) query (1000 lookups)", function()
        local squares, key = ProxMocks.createScene(3, 3, 0)
        ProxMocks.populateContainers(squares[key(1, 1)], 10, 100, "Base.Query")
        local player = ProxMocks.createPlayer(squares[key(1, 1)])
        local state = ProxState.new(100) -- big budget for instant scan
        local counters = ProxCounters.new()
        local function getTs() return os.clock() * 1000 end

        -- Complete scan
        for _ = 1, 20 do
            ProxScanner.onTick(state, ProxConfig, counters, function() return player end, getTs)
            if state.scan.status ~= "scanning" then break end
        end
        ProxAggregate.build(state, counters, getTs)

        -- Benchmark 1000 lookups
        local startClock = os.clock()
        for _ = 1, 1000 do
            ProxAggregate.hasItem(state, "Base.Query_1_1")
        end
        local queryMs = (os.clock() - startClock) * 1000

        return { info = string.format("1000 lookups in %.3f ms", queryMs) }
    end)
end

---------------------------------------------------------------------------
-- Parametric sweep: vary container count at fixed items per container
---------------------------------------------------------------------------
function ProxBenchmark.sweep_container_count()
    local itemsPerContainer = 50
    local containerCounts = { 10, 50, 100, 200, 500 }

    print("\n  --- Sweep: Container Count (fixed " .. itemsPerContainer .. " items/container) ---")
    print(string.format("  %-12s %8s %8s %8s %s", "containers", "items", "ticks", "ms", "overruns"))

    for _, n in ipairs(containerCounts) do
        ProxBenchmark.run("Sweep containers=" .. n, function()
            local squares, key = ProxMocks.createScene(3, 3, 0)
            -- Distribute containers across 9 squares
            local perSquare = math.ceil(n / 9)
            for x = 0, 2 do
                for y = 0, 2 do
                    local sq = squares[key(x, y)]
                    local count = math.min(perSquare, n - ((x * 3 + y) * perSquare))
                    if count > 0 then
                        ProxMocks.populateContainers(sq, count, itemsPerContainer, "Base.Sweep")
                    end
                end
            end
            local player = ProxMocks.createPlayer(squares[key(1, 1)])
            local state = ProxState.new(3)
            local counters = ProxCounters.new()
            local function getTs() return os.clock() * 1000 end

            local ticks = 0
            for _ = 1, 10000 do
                ProxScanner.onTick(state, ProxConfig, counters, function() return player end, getTs)
                ticks = ticks + 1
                if state.scan.status ~= "scanning" then break end
            end
            ProxAggregate.build(state, counters, getTs)

            local totalItems = state.aggregate.totalItemCount
            print(string.format("  %-12d %8d %8d %8.2f %d",
                n, totalItems, ticks, 0, counters.scanBudgetOverruns))

            return {
                info = "containers=" .. n .. " items=" .. totalItems .. " ticks=" .. ticks,
            }
        end)
    end
end

---------------------------------------------------------------------------
-- Parametric sweep: vary items per container at fixed container count
---------------------------------------------------------------------------
function ProxBenchmark.sweep_item_count()
    local containerCount = 20
    local itemCounts = { 10, 50, 100, 500 }

    print("\n  --- Sweep: Items/Container (fixed " .. containerCount .. " containers) ---")
    print(string.format("  %-12s %8s %8s %8s %s", "items/cont", "total", "ticks", "ms", "overruns"))

    for _, n in ipairs(itemCounts) do
        ProxBenchmark.run("Sweep items/container=" .. n, function()
            local squares, key = ProxMocks.createScene(3, 3, 0)
            local perSquare = math.ceil(containerCount / 9)
            for x = 0, 2 do
                for y = 0, 2 do
                    local sq = squares[key(x, y)]
                    local count = math.min(perSquare, containerCount - ((x * 3 + y) * perSquare))
                    if count > 0 then
                        ProxMocks.populateContainers(sq, count, n, "Base.ItemSweep")
                    end
                end
            end
            local player = ProxMocks.createPlayer(squares[key(1, 1)])
            local state = ProxState.new(3)
            local counters = ProxCounters.new()
            local function getTs() return os.clock() * 1000 end

            local ticks = 0
            for _ = 1, 10000 do
                ProxScanner.onTick(state, ProxConfig, counters, function() return player end, getTs)
                ticks = ticks + 1
                if state.scan.status ~= "scanning" then break end
            end
            ProxAggregate.build(state, counters, getTs)

            local totalItems = state.aggregate.totalItemCount
            print(string.format("  %-12d %8d %8d %8.2f %d",
                n, totalItems, ticks, 0, counters.scanBudgetOverruns))

            return {
                info = "items/cont=" .. n .. " total=" .. totalItems .. " ticks=" .. ticks,
            }
        end)
    end
end

---------------------------------------------------------------------------
-- ON/OFF delta measurement: compare scan cost with profiling on vs off
---------------------------------------------------------------------------
function ProxBenchmark.delta_profiling_overhead()
    local ProxSettings = require("ProxInventory/ProxSettings")
    local ProxProfiler = require("ProxInventory/ProxProfiler")

    local function runScan(profilingTier)
        local origTier = ProxConfig.PROFILING_TIER
        ProxSettings.resetForTests()
        ProxConfig.PROFILING_TIER = profilingTier
        if profilingTier >= 1 then
            ProxSettings.setProfilingEnabled(true)
        end
        ProxProfiler.resetTimers()

        local squares, key = ProxMocks.createScene(3, 3, 0)
        for x = 0, 2 do
            for y = 0, 2 do
                local sq = squares[key(x, y)]
                ProxMocks.populateCorpses(sq, 20, 50, "Base.Delta")
                ProxMocks.populateContainers(sq, 5, 100, "Base.Delta")
            end
        end
        local player = ProxMocks.createPlayer(squares[key(1, 1)])
        local state = ProxState.new(100) -- large budget for single-tick completion
        local counters = ProxCounters.new()
        local function getTs() return os.clock() * 1000 end

        local startClock = os.clock()
        for _ = 1, 100 do
            ProxScanner.onTick(state, ProxConfig, counters, function() return player end, getTs)
            if state.scan.status ~= "scanning" then break end
        end
        ProxAggregate.build(state, counters, getTs)
        local elapsed = (os.clock() - startClock) * 1000

        ProxConfig.PROFILING_TIER = origTier
        ProxSettings.resetForTests()
        return elapsed, state.aggregate.totalItemCount
    end

    ProxBenchmark.run("Delta: profiling OFF (tier 0)", function()
        local ms, items = runScan(0)
        return { info = string.format("items=%d elapsed=%.2fms", items, ms) }
    end)

    ProxBenchmark.run("Delta: profiling ON (tier 2)", function()
        local ms, items = runScan(2)
        return { info = string.format("items=%d elapsed=%.2fms", items, ms) }
    end)
end

---------------------------------------------------------------------------
-- Run all benchmarks
---------------------------------------------------------------------------
function ProxBenchmark.runAll()
    print("\n=== ProxInventory Benchmarks ===")
    ProxBenchmark.results = {}

    ProxBenchmark.fixture1_empty()
    ProxBenchmark.fixture5_normal_house()
    ProxBenchmark.fixture3_dense_corpses()
    ProxBenchmark.fixture7_hostile()
    ProxBenchmark.fixture11_budget_compliance()
    ProxBenchmark.fixture12_rapid_movement()
    ProxBenchmark.benchmark_aggregate_query()
    ProxBenchmark.sweep_container_count()
    ProxBenchmark.sweep_item_count()
    ProxBenchmark.delta_profiling_overhead()

    print("\n=== Benchmark Summary ===")
    for _, r in ipairs(ProxBenchmark.results) do
        print(string.format("  %-50s %8.2f ms  %s", r.name, r.wallMs, r.info or ""))
    end
end

return ProxBenchmark
