-- ============================================================================
-- MARKET SENSE: REGISTRY HOOK
-- ============================================================================
-- Boots the MarketSense catalog from its persisted runtime cache, refreshes
-- SandboxVars pricing policy when a world loads (SP, Coop, Dedicated MP),
-- and clears session queues/caches on OnMainMenuEnter / OnResetLua.
-- ============================================================================

require "MarketSense/MS_PublicAPI"

local function onBootLoad()
    if not MarketSense or type(MarketSense.EnsureRuntimeRegistryLoaded) ~= "function" then
        if MarketSense and type(MarketSense.Log) == "function" then
            MarketSense.Log("Error", "Init", "Missing MarketSense runtime registry loader.")
        end
        return
    end

    local catalog = MarketSense.EnsureRuntimeRegistryLoaded(false)

    if type(MarketSense.Log) == "function" then
        local count = type(catalog) == "table" and tonumber(catalog.total) or 0
        MarketSense.Log("Info", "Init", "Loaded " .. tostring(count) .. " items into the MarketSense catalog.")
    end
end

local function onWorldSandboxReady()
    if MarketSense and type(MarketSense.RefreshSandboxPolicy) == "function" then
        MarketSense.RefreshSandboxPolicy()
    end
    if MarketSense and type(MarketSense.EnsureRuntimeRegistryLoaded) == "function" then
        MarketSense.EnsureRuntimeRegistryLoaded(false)
    end
end

local function onSessionReset()
    if MarketSense and type(MarketSense.ResetSessionState) == "function" then
        MarketSense.ResetSessionState()
    end
end

if Events and not MarketSense._lifecycleHooksInstalled then
    MarketSense._lifecycleHooksInstalled = true
    if Events.OnGameBoot and type(Events.OnGameBoot.Add) == "function" then
        Events.OnGameBoot.Add(onBootLoad)
    end
    if Events.OnInitGlobalModData and type(Events.OnInitGlobalModData.Add) == "function" then
        Events.OnInitGlobalModData.Add(onWorldSandboxReady)
    end
    local readiness = PsychopatzCore and PsychopatzCore.WorldReadiness or nil
    if readiness and type(readiness.OnPersistenceLoaded) == "function" then
        readiness.OnPersistenceLoaded("marketsense.sandbox_policy", onWorldSandboxReady, 15)
    else
        if Events.OnServerStarted and type(Events.OnServerStarted.Add) == "function" then
            Events.OnServerStarted.Add(onWorldSandboxReady)
        end
        if Events.OnGameStart and type(Events.OnGameStart.Add) == "function" then
            Events.OnGameStart.Add(onWorldSandboxReady)
        end
    end
    if Events.OnMainMenuEnter and type(Events.OnMainMenuEnter.Add) == "function" then
        Events.OnMainMenuEnter.Add(onSessionReset)
    end
    if Events.OnResetLua and type(Events.OnResetLua.Add) == "function" then
        Events.OnResetLua.Add(onSessionReset)
    end
end
