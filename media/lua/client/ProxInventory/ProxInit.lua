-- ProxInit: Mod initialization. Event registration, multiplayer guard, health check.
-- This is the single entry point for the client-side mod.

local ProxConfig = require("ProxInventory/ProxConfig")
local ProxState = require("ProxInventory/ProxState")
local ProxCounters = require("ProxInventory/ProxCounters")
local ProxScanner = require("ProxInventory/ProxScanner")
local ProxProfiler = require("ProxInventory/ProxProfiler")
local ProxEvents = require("ProxInventory/ProxEvents")
local ProxIntegration = require("ProxInventory/ProxIntegration")

local ProxInit = {}

-- Singleton state for single-player
local proxState = nil
local counters = nil
local initialized = false

-- Accessor closures for event handlers
local function getState() return proxState end
local function getCounters() return counters end
local function getConfig() return ProxConfig end
local function getScanner() return ProxScanner end

local function getTimestamp()
    return getTimestampMs()
end

local function getPlayer()
    return getSpecificPlayer(0)
end

-- OnTick handler: drives the scanner.
local function onTick(tickNumber)
    if not proxState then return end

    local completed = ProxScanner.onTick(
        proxState, ProxConfig, counters, getPlayer, getTimestamp
    )

    if completed then
        -- Scan finished: trigger vanilla UI refresh so our integration listener
        -- can inject the newly-discovered containers.
        if ISInventoryPage and ISInventoryPage.dirtyUI then
            ISInventoryPage.dirtyUI()
        end
    end
end

-- Called on game boot to initialize the mod.
local function onGameBoot()
    -- Multiplayer guard
    if not ProxConfig.MULTIPLAYER_ENABLED then
        if isClient() or isServer() then
            print("[ProxInventory] Disabled: multiplayer not supported in v1")
            return
        end
    end

    -- Initialize state
    proxState = ProxState.new(ProxConfig.SCAN_BUDGET_MS)
    counters = ProxCounters.new()
    initialized = true

    -- Create event handlers
    local eventHandlers = ProxEvents.createHandlers(
        getState, getConfig, getCounters, getScanner, getTimestamp
    )

    local refreshHandler = ProxIntegration.createHandler(
        getState, getConfig, getCounters
    )

    -- Register event listeners (additive, zero conflict)
    Events.OnTick.Add(onTick)
    Events.OnRefreshInventoryWindowContainers.Add(refreshHandler)
    Events.OnObjectAdded.Add(eventHandlers.onObjectAdded)
    Events.OnObjectAboutToBeRemoved.Add(eventHandlers.onObjectAboutToBeRemoved)

    -- Startup health check
    ProxProfiler.printStartupHealth(ProxConfig)
    print("[ProxInventory] Hooks: OnTick=OK, OnRefreshInventoryWindowContainers=OK, OnObjectAdded=OK, OnObjectAboutToBeRemoved=OK")
end

-- Register on game boot
Events.OnGameBoot.Add(onGameBoot)

-- Expose for diagnostics / testing
ProxInit.getState = getState
ProxInit.getCounters = getCounters

-- Console command for profiling report
function ProxInit.report()
    if not proxState or not counters then
        print("[ProxInventory] Not initialized")
        return
    end
    local report = ProxProfiler.generateReport(proxState, counters, getTimestamp)
    if report then
        print(report)
    else
        print("[ProxInventory] Profiling tier < 2, no report. Set PROFILING_TIER=2 in ProxConfig.")
        -- Print counters even at tier 0
        print("[ProxInventory] Counters:")
        for k, v in pairs(counters) do
            if v ~= 0 then
                print("  " .. k .. " = " .. tostring(v))
            end
        end
    end
end

return ProxInit
