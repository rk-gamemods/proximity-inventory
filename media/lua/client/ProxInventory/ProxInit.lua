-- ProxInit: Mod initialization. Event registration, multiplayer guard, health check.
-- This is the single entry point for the client-side mod.

local ProxConfig = require("ProxInventory/ProxConfig")
local ProxState = require("ProxInventory/ProxState")
local ProxCounters = require("ProxInventory/ProxCounters")
local ProxScanner = require("ProxInventory/ProxScanner")
local ProxProfiler = require("ProxInventory/ProxProfiler")
local ProxProfilerUI = require("ProxInventory/ProxProfilerUI")
local ProxSettings = require("ProxInventory/ProxSettings")
local ProxEvents = require("ProxInventory/ProxEvents")
local ProxIntegration = require("ProxInventory/ProxIntegration")
local ProxHighlight = require("ProxInventory/ProxHighlight")
local ProxNeighborhood = require("ProxInventory/ProxNeighborhood")
require("ProxInventory/ProxSettingsUI")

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

local function syncProfilerOverlay()
    local show = ProxSettings.isProfilingEnabled() and ProxSettings.isProfilerOverlayVisible()
    ProxProfilerUI.setVisible(show)
end

local function onKeyStartPressed(key)
    -- Profiler toggle: entire system on/off (collection + overlay)
    local profilerKey = ProxSettings.getProfilerHotkey()
    if profilerKey ~= 0 and key == profilerKey then
        ProxSettings.toggleProfiling()
        syncProfilerOverlay()
        if ProxSettings.isProfilingEnabled() then
            print("[ProxInventory] Profiler ON")
        else
            print("[ProxInventory] Profiler OFF")
        end
        return
    end

    -- Export report hotkey
    local exportKey = ProxSettings.getExportHotkey()
    if exportKey ~= 0 and key == exportKey then
        ProxInit.exportReport()
        return
    end
end

-- OnTick handler: drives the scanner.
local function onTick(tickNumber)
    if not proxState then return end

    local completed = ProxScanner.onTick(
        proxState, ProxConfig, counters, getPlayer, getTimestamp
    )

    if completed then
        -- Scan finished: trigger vanilla UI refresh so our integration listener
        -- can re-materialize the unified virtual inventory tab.
        if ISInventoryPage and ISInventoryPage.dirtyUI then
            ISInventoryPage.dirtyUI()
        end
    end

    ProxHighlight.update(
        proxState,
        ProxIntegration.getVirtualContainer and ProxIntegration.getVirtualContainer() or nil,
        0,
        ProxSettings.shouldHighlightSourcesWhenVirtualSelected()
    )
end

-- Called on game start (world loaded, player exists) to initialize the mod.
local function onGameStart()
    ProxSettings.initFromConfig(ProxConfig)
    ProxProfilerUI.bind(getState, getCounters, getTimestamp, function()
        return ProxIntegration.getMaterializerState and ProxIntegration.getMaterializerState() or nil
    end)
    syncProfilerOverlay()

    -- Multiplayer guard
    if not ProxConfig.MULTIPLAYER_ENABLED then
        if isClient() or isServer() then
            print("[ProxInventory] Disabled: multiplayer not supported in v1")
            return
        end
    end

    -- Initialize IsoDirections-dependent data now that PZ globals exist
    ProxNeighborhood.init()

    -- Initialize state
    proxState = ProxState.new(ProxConfig.SCAN_BUDGET_MS)
    counters = ProxCounters.new()
    initialized = true

    -- Create event handlers (matStateRef is lazy — ProxIntegration.materializerState
    -- is set by createHandler below, but the closure isn't called until events fire)
    local function getMatState() return ProxIntegration.materializerState end
    local eventHandlers = ProxEvents.createHandlers(
        getState, getConfig, getCounters, getScanner, getTimestamp, getMatState
    )

    local function getFPS()
        if getAverageFPS then return getAverageFPS() end
        return nil
    end

    local function isPlayerMoving()
        local p = getSpecificPlayer(0)
        if p and p.isPlayerMoving then
            return p:isPlayerMoving()
        end
        return false
    end

    local refreshHandler = ProxIntegration.createHandler(
        getState, getConfig, getCounters, nil, getTimestamp, getFPS, isPlayerMoving
    )

    -- Register event listeners (additive, zero conflict)
    Events.OnTick.Add(onTick)
    Events.OnKeyStartPressed.Add(onKeyStartPressed)
    Events.OnRefreshInventoryWindowContainers.Add(refreshHandler)
    Events.OnObjectAdded.Add(eventHandlers.onObjectAdded)
    Events.OnObjectAboutToBeRemoved.Add(eventHandlers.onObjectAboutToBeRemoved)
    Events.OnContainerUpdate.Add(eventHandlers.onContainerUpdate)

    -- Startup health check
    ProxProfiler.printStartupHealth(ProxConfig)
    print("[ProxInventory] Hooks: OnTick, OnRefreshInventoryWindowContainers, OnObjectAdded, OnObjectAboutToBeRemoved, OnContainerUpdate")
end

-- Register on game start (world loaded, player exists)
Events.OnGameStart.Add(onGameStart)

-- Expose for diagnostics / testing
ProxInit.getState = getState
ProxInit.getCounters = getCounters

-- Console command for profiling report (prints to console.txt)
function ProxInit.report()
    if not proxState or not counters then
        print("[ProxInventory] Not initialized")
        return
    end
    local report = ProxProfiler.generateReport(proxState, counters, getTimestamp)
    if report then
        print(report)
    else
        print("[ProxInventory] Profiler is OFF. Press " .. ProxSettings.getKeyDisplayName(ProxSettings.getProfilerHotkey()) .. " to enable.")
        -- Print counters even at tier 0
        print("[ProxInventory] Counters:")
        for k, v in pairs(counters) do
            if v ~= 0 then
                print("  " .. k .. " = " .. tostring(v))
            end
        end
    end
end

-- Export profiling report to a timestamped file in the Zomboid user directory.
function ProxInit.exportReport()
    if not proxState or not counters then
        print("[ProxInventory] Not initialized - cannot export report")
        return
    end
    if not ProxSettings.isProfilingEnabled() then
        print("[ProxInventory] Profiler is OFF. Press " .. ProxSettings.getKeyDisplayName(ProxSettings.getProfilerHotkey()) .. " to enable, then export.")
        return
    end

    local report = ProxProfiler.generateReport(proxState, counters, getTimestamp)
    if not report then
        print("[ProxInventory] No report data available")
        return
    end

    -- Build timestamped filename
    local timestamp = "unknown"
    if os and os.date then
        timestamp = os.date("%Y-%m-%d_%H-%M-%S")
    elseif getGameTime then
        local gt = getGameTime()
        if gt then
            timestamp = tostring(gt:getYear()) .. "-" .. tostring(gt:getMonth()) .. "-" .. tostring(gt:getDay())
                .. "_" .. tostring(gt:getHour()) .. "-" .. tostring(gt:getMinutes())
        end
    end
    local filename = "ProxInventory_Report_" .. timestamp .. ".txt"

    -- Write using PZ file API
    if not getFileWriter then
        -- Fallback: print to console if file API unavailable
        print("[ProxInventory] File API unavailable, printing report to console instead:")
        print(report)
        return
    end

    local writer = getFileWriter(filename, true, false)
    if not writer then
        print("[ProxInventory] Failed to open file for writing: " .. filename)
        return
    end

    -- Write report line by line
    for line in report:gmatch("([^\n]*)\n?") do
        writer:writeln(line)
    end
    writer:close()

    print("[ProxInventory] Report exported: " .. filename)
    print("[ProxInventory] File location: your Zomboid user folder (e.g. C:\\Users\\<you>\\Zomboid\\)")
end

function ProxInit.resetStats()
    if counters then
        ProxCounters.reset(counters)
    end
    ProxProfiler.resetTimers()
    ProxProfilerUI.refreshNow()
    print("[ProxInventory] Profiling stats reset")
end

function ProxInit.snapshot(name)
    name = name or ("snap_" .. tostring(os and os.time and os.time() or 0))
    local snap = ProxProfiler.saveSnapshot(name, counters)
    if snap then
        print("[ProxInventory] Snapshot saved: " .. name)
    else
        print("[ProxInventory] Snapshot failed")
    end
end

function ProxInit.syncProfilerOverlay()
    syncProfilerOverlay()
end

return ProxInit
