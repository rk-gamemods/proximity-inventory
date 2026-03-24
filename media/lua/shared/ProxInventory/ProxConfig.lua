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

-- Budgeted scanning
ProxConfig.SCAN_BUDGET_MS = 3
ProxConfig.STALE_CHECK_INTERVAL_TICKS = 30
ProxConfig.OBJECTS_PER_BUDGET_CHECK = 50

-- Diagnostics
ProxConfig.DEBUG_LOG_EXCLUSIONS = false
ProxConfig.PROFILING_TIER = 0

-- Version
ProxConfig.VERSION = "0.1.0"
ProxConfig.MOD_ID = "ProximityInventoryLocal"

return ProxConfig
