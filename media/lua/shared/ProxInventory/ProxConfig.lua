-- ProxConfig: Central configuration module.
-- ALL feature flags and constants defined HERE only. Other modules require and read.

local ProxConfig = {}

-- Spatial bounds
ProxConfig.MAX_NEIGHBORHOOD_SQUARES = 9
ProxConfig.SAME_Z_ONLY = true

-- Source type gates
ProxConfig.INCLUDE_FURNITURE_CONTAINERS = true
ProxConfig.INCLUDE_CORPSE_CONTAINERS = true
ProxConfig.INCLUDE_WORLD_ITEMS = true
ProxConfig.INCLUDE_VEHICLES = false
ProxConfig.INCLUDE_NESTED_CONTAINERS = false

-- Scope
ProxConfig.MULTIPLAYER_ENABLED = false

-- Settle timer: defer scanning while player is moving
ProxConfig.SETTLE_TICKS_REQUIRED = 15  -- idle ticks before scan starts (~250ms at 60fps)
ProxConfig.SETTLE_CHECK_MOVEMENT = true -- use isPlayerMoving() for sub-tile detection

-- Budgeted scanning
ProxConfig.SCAN_BUDGET_MS = 3          -- baseline per-tick ms budget
ProxConfig.SCAN_BUDGET_MIN_MS = 1      -- hard floor (settings cannot go below)
ProxConfig.SCAN_BUDGET_MAX_MS = 8      -- hard ceiling (adaptive cannot exceed)
ProxConfig.SCAN_BUDGET_ADAPTIVE = true -- auto-widen on repeated scan cancels
ProxConfig.ADAPTIVE_CANCEL_THRESHOLD = 3  -- consecutive cancels before bump
ProxConfig.ADAPTIVE_BUMP_MS = 1        -- ms added per adaptation step
ProxConfig.ADAPTIVE_DECAY_MS = 0.5     -- ms removed per successful completion
ProxConfig.STALE_CHECK_INTERVAL_TICKS = 30
ProxConfig.OBJECTS_PER_BUDGET_CHECK = 50

-- Virtual inventory tab
ProxConfig.VIRTUAL_TAB_LABEL = "Nearby"

-- Materializer budget (ms per OnRefresh tick)
ProxConfig.MAT_BUDGET_MS = 2             -- default budget at normal FPS (40-60)
ProxConfig.MAT_BUDGET_LOW_MS = 0.5       -- budget when FPS < MAT_FPS_CRITICAL
ProxConfig.MAT_BUDGET_MED_MS = 1         -- budget when FPS < MAT_FPS_NORMAL
ProxConfig.MAT_BUDGET_HIGH_MS = 3        -- budget when FPS > MAT_FPS_HIGH (headroom)

-- FPS thresholds for adaptive budget
ProxConfig.MAT_FPS_CRITICAL = 30         -- below this: minimum budget (survival mode)
ProxConfig.MAT_FPS_NORMAL = 45           -- below this: medium budget
ProxConfig.MAT_FPS_HIGH = 60             -- above this: extra budget (headroom)
ProxConfig.MAT_FPS_SAMPLE_INTERVAL = 30  -- ticks between FPS samples (~0.5s @ 60fps)

-- Diagnostics
ProxConfig.DEBUG_LOG_EXCLUSIONS = false
ProxConfig.PROFILING_TIER = 0

-- Version
ProxConfig.VERSION = "0.2.0"
ProxConfig.MOD_ID = "ProximityInventoryLocal"

return ProxConfig
