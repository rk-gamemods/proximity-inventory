-- ProxSettings: Runtime-togglable settings loaded from Mod Options.
-- Shared module so both client and shared code can read live values.

local ProxSettings = {
    profilingEnabled = false,
    profilerOverlayVisible = false,
    profilerHotkey = 0,
    exportHotkey = 0,
    highlightSourcesWhenVirtualSelected = true,
}

function ProxSettings.initFromConfig(config)
    if config == nil then return end
    if ProxSettings._initializedFromConfig then return end
    ProxSettings.profilingEnabled = (config.PROFILING_TIER or 0) >= 1
    ProxSettings.profilerOverlayVisible = false
    -- NOTE: Do NOT reset profilerHotkey, exportHotkey, or highlightSourcesWhenVirtualSelected
    -- here. ModOptions loadSettings() runs on OnGameBoot (before OnGameStart calls this)
    -- and has already set these values from saved user preferences.
    ProxSettings._initializedFromConfig = true
end

function ProxSettings.setProfilingEnabled(enabled)
    ProxSettings.profilingEnabled = enabled == true
    if not ProxSettings.profilingEnabled then
        ProxSettings.profilerOverlayVisible = false
    end
end

function ProxSettings.isProfilingEnabled()
    return ProxSettings.profilingEnabled == true
end

function ProxSettings.getProfilingTier(config)
    if ProxSettings.isProfilingEnabled() then
        return 2
    end
    return (config and config.PROFILING_TIER) or 0
end

-- Toggle entire profiling system: collection + overlay on/off together.
function ProxSettings.toggleProfiling()
    if ProxSettings.isProfilingEnabled() then
        ProxSettings.setProfilingEnabled(false)
        ProxSettings.profilerOverlayVisible = false
    else
        ProxSettings.setProfilingEnabled(true)
        ProxSettings.profilerOverlayVisible = true
    end
    return ProxSettings.profilingEnabled
end

function ProxSettings.isProfilerOverlayVisible()
    return ProxSettings.profilerOverlayVisible == true
end

function ProxSettings.setProfilerHotkey(keyCode)
    local key = tonumber(keyCode) or 0
    if key < 0 then key = 0 end
    ProxSettings.profilerHotkey = key
end

function ProxSettings.getProfilerHotkey()
    return tonumber(ProxSettings.profilerHotkey) or 0
end

function ProxSettings.setExportHotkey(keyCode)
    local key = tonumber(keyCode) or 0
    if key < 0 then key = 0 end
    ProxSettings.exportHotkey = key
end

function ProxSettings.getExportHotkey()
    return tonumber(ProxSettings.exportHotkey) or 0
end

-- Return human-readable name for a key code.
function ProxSettings.getKeyDisplayName(keyCode)
    if keyCode == 0 then return "none" end
    if Keyboard then
        for k, v in pairs(Keyboard) do
            if v == keyCode and type(k) == "string" and type(v) == "number" then
                local prefix = "KEY_"
                if k:sub(1, #prefix) == prefix then
                    return k:sub(#prefix + 1)
                end
            end
        end
    end
    return "key" .. tostring(keyCode)
end

function ProxSettings.setHighlightSourcesWhenVirtualSelected(enabled)
    ProxSettings.highlightSourcesWhenVirtualSelected = enabled ~= false
end

function ProxSettings.shouldHighlightSourcesWhenVirtualSelected()
    return ProxSettings.highlightSourcesWhenVirtualSelected ~= false
end

function ProxSettings.resetForTests()
    ProxSettings.profilingEnabled = false
    ProxSettings.profilerOverlayVisible = false
    ProxSettings.profilerHotkey = 0
    ProxSettings.exportHotkey = 0
    ProxSettings.highlightSourcesWhenVirtualSelected = true
    ProxSettings._initializedFromConfig = false
end

return ProxSettings
