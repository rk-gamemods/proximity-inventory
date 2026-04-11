-- ProxProfilerUI: draggable ISPanel overlay for runtime profiling.

require "ISUI/ISPanel"

local ProxProfiler = require("ProxInventory/ProxProfiler")
local ProxSettings = require("ProxInventory/ProxSettings")

local FONT = UIFont.Small
local FONT_HGT = getTextManager():getFontHeight(FONT)
local LINE_SPACING = FONT_HGT + 2
local PADDING_X = 10
local PADDING_Y = 8
local PANEL_W = 440

-- Module-level refs bound by ProxProfilerUI.bind()
local getStateRef = nil
local getCountersRef = nil
local getTimestampRef = nil
local getMatStateRef = nil

local ProxProfilerUI = {
    visible = false,
    panel = nil,
    refreshIntervalMs = 250,
    lastRefreshAtMs = -1,
    cachedLines = {},
}

-- ── ISPanel subclass ──────────────────────────────────────────────

local ProxOverlayPanel = ISPanel:derive("ProxOverlayPanel")

function ProxOverlayPanel:new(x, y, w, h)
    local o = ISPanel:new(x, y, w, h)
    setmetatable(o, self)
    self.__index = self
    o.moveWithMouse = true
    o.background = true
    o.backgroundColor = { r = 0.0, g = 0.0, b = 0.0, a = 0.65 }
    o.borderColor = { r = 0.3, g = 0.5, b = 0.3, a = 0.6 }
    return o
end

function ProxOverlayPanel:render()
    ISPanel.render(self)

    local lines = ProxProfilerUI.cachedLines
    if not lines or #lines == 0 then return end

    local x = PADDING_X
    local y = PADDING_Y

    for i, line in ipairs(lines) do
        if i == #lines and line:sub(1, 1) == "[" then
            -- Hotkey hints: dimmer
            self:drawText(line, x, y, 0.55, 0.65, 0.55, 0.85, FONT)
        else
            -- Normal profiler line: bright green-white with shadow
            self:drawText(line, x + 1, y + 1, 0.0, 0.0, 0.0, 0.6, FONT)
            self:drawText(line, x, y, 0.88, 0.98, 0.88, 1.0, FONT)
        end
        y = y + LINE_SPACING
    end
end

function ProxOverlayPanel:onMouseDown(x, y)
    ISPanel.onMouseDown(self, x, y)
    return true
end

-- ── Data helpers ──────────────────────────────────────────────────

local function getTimestampSafe()
    if getTimestampRef then
        return getTimestampRef()
    end
    return 0
end

local function buildHotkeyHintLine()
    local parts = {}
    local profilerKey = ProxSettings.getProfilerHotkey()
    if profilerKey ~= 0 then
        parts[#parts + 1] = "[" .. ProxSettings.getKeyDisplayName(profilerKey) .. "] close profiler"
    end
    local exportKey = ProxSettings.getExportHotkey()
    if exportKey ~= 0 then
        parts[#parts + 1] = "[" .. ProxSettings.getKeyDisplayName(exportKey) .. "] export report"
    end
    if #parts == 0 then return nil end
    return table.concat(parts, " | ")
end

local function refreshCache(force)
    local now = getTimestampSafe()
    if not force and ProxProfilerUI.lastRefreshAtMs >= 0 and (now - ProxProfilerUI.lastRefreshAtMs) < ProxProfilerUI.refreshIntervalMs then
        return
    end

    local state = getStateRef and getStateRef() or nil
    local counters = getCountersRef and getCountersRef() or nil
    local matState = getMatStateRef and getMatStateRef() or nil
    ProxProfilerUI.cachedLines = ProxProfiler.buildOverlayLines(state, counters, matState)

    local hint = buildHotkeyHintLine()
    if hint then
        ProxProfilerUI.cachedLines[#ProxProfilerUI.cachedLines + 1] = hint
    end

    -- Resize panel height to fit content
    if ProxProfilerUI.panel then
        local lineCount = #ProxProfilerUI.cachedLines
        local newH = (lineCount * LINE_SPACING) + (PADDING_Y * 2)
        ProxProfilerUI.panel:setHeight(newH)
    end

    ProxProfilerUI.lastRefreshAtMs = now
end

-- OnTick driver for refresh (only active while panel is visible)
local function onTickRefresh()
    refreshCache(false)
end

-- ── Public API ────────────────────────────────────────────────────

function ProxProfilerUI.bind(getStateFn, getCountersFn, getTimestampFn, getMatStateFn)
    getStateRef = getStateFn
    getCountersRef = getCountersFn
    getTimestampRef = getTimestampFn
    getMatStateRef = getMatStateFn
    ProxProfilerUI.lastRefreshAtMs = -1
end

function ProxProfilerUI.refreshNow()
    ProxProfilerUI.lastRefreshAtMs = -1
    refreshCache(true)
end

function ProxProfilerUI.setVisible(visible)
    local nextVisible = visible == true
    if ProxProfilerUI.visible == nextVisible then
        if nextVisible then
            ProxProfilerUI.refreshNow()
        end
        return
    end

    ProxProfilerUI.visible = nextVisible
    if nextVisible then
        if not ProxProfilerUI.panel then
            local startH = (8 * LINE_SPACING) + (PADDING_Y * 2)
            ProxProfilerUI.panel = ProxOverlayPanel:new(24, 180, PANEL_W, startH)
            ProxProfilerUI.panel:initialise()
            ProxProfilerUI.panel:setAlwaysOnTop(true)
        end
        ProxProfilerUI.panel:addToUIManager()
        ProxProfilerUI.panel:setVisible(true)
        Events.OnTick.Add(onTickRefresh)
        ProxProfilerUI.refreshNow()
    else
        if ProxProfilerUI.panel then
            ProxProfilerUI.panel:setVisible(false)
            ProxProfilerUI.panel:removeFromUIManager()
        end
        Events.OnTick.Remove(onTickRefresh)
    end
end

function ProxProfilerUI.isVisible()
    return ProxProfilerUI.visible == true
end

return ProxProfilerUI
