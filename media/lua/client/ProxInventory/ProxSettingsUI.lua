-- ProxSettingsUI: Registers runtime mod options for profiling hotkeys and virtual-source highlighting.

require("PZAPI/ModOptions")

local ProxSettings = require("ProxInventory/ProxSettings")

local MOD_OPTIONS_ID = "ProximityInventoryLocal"
local options = nil

local function getDefaultProfilerHotkey()
    -- No default hotkey — profiler is a debug tool, not a standard feature.
    -- Users can bind a key manually via Mod Options if they want it.
    return 0
end

local function getDefaultExportHotkey()
    if Keyboard and Keyboard.KEY_F7 then
        return Keyboard.KEY_F7
    end
    return 0
end

local function ensureOptions()
    if options then return options end

    options = PZAPI.ModOptions:create(MOD_OPTIONS_ID, "Proximity Inventory Local")
    options:addDescription("Runtime settings for the profiler and nearby-source highlighting. Press the profiler hotkey in-game to toggle profiling and the overlay on/off.")
    options:addKeyBind(
        "ProfilerToggleHotkey",
        "Toggle profiler (collection + overlay)",
        ProxSettings.getProfilerHotkey() ~= 0 and ProxSettings.getProfilerHotkey() or getDefaultProfilerHotkey(),
        "Toggles the entire profiling system on/off: timer collection, counters, and the in-game overlay."
    )
    options:addKeyBind(
        "ExportReportHotkey",
        "Export profiling report to file",
        ProxSettings.getExportHotkey() ~= 0 and ProxSettings.getExportHotkey() or getDefaultExportHotkey(),
        "Writes a detailed profiling report to a timestamped file in your Zomboid user folder. Only works while profiling is active."
    )
    options:addTickBox(
        "HighlightVirtualSources",
        "Highlight nearby source containers when Nearby tab is selected",
        ProxSettings.shouldHighlightSourcesWhenVirtualSelected(),
        "Uses the same world highlight style as vanilla selected containers for all contributing nearby sources."
    )
    options:addButton(
        "ResetProfilerStats",
        "Reset profiling stats",
        "Clears accumulated counters and timer samples for a fresh measurement run.",
        function()
            local init = require("ProxInventory/ProxInit")
            if init and init.resetStats then
                init.resetStats()
            else
                print("[ProxInventory] Reset unavailable: mod not initialized yet")
            end
        end,
        nil
    )

    function options:apply()
        local hotkeyOption = self:getOption("ProfilerToggleHotkey")
        local exportOption = self:getOption("ExportReportHotkey")
        local highlightOption = self:getOption("HighlightVirtualSources")
        if hotkeyOption then
            ProxSettings.setProfilerHotkey(hotkeyOption:getValue())
        end
        if exportOption then
            ProxSettings.setExportHotkey(exportOption:getValue())
        end
        if highlightOption then
            ProxSettings.setHighlightSourcesWhenVirtualSelected(highlightOption:getValue())
        end
    end

    return options
end

local function loadSettings()
    ensureOptions()
    PZAPI.ModOptions:load()
    if options and options.apply then
        options:apply()
    end
end

Events.OnGameBoot.Add(loadSettings)

return {
    ensureOptions = ensureOptions,
    loadSettings = loadSettings,
}
