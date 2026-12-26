-- MarketSense ItemsRegistry scheduled rebuild, persistence, and readiness gating.
local Shared = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_Shared"
local IO = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_IO"
local Build = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_Build"
local Catalog = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_RuntimeCatalog"

local Rebuild = {}
local Registry = Shared.Registry

local REBUILD_TICK_ID = "marketsense.items_registry.rebuild"

local function prepareRebuild()
    local runtimeRules = Shared.ensureRuntimeRules()
    if runtimeRules and runtimeRules.reset then
        runtimeRules.reset()
        runtimeRules.loaded = false
    end

    if MarketSense.YieldResolver and type(MarketSense.YieldResolver.clear) == "function" then
        MarketSense.YieldResolver.clear()
    end
end

local function persistGeneratedItems(generatedItems, reason, activeState, previousCatalog)
    local rebuildReason = tostring(reason or "rebuild")
    activeState = activeState or Shared.buildActiveModState()
    previousCatalog = previousCatalog or IO.loadCatalog()

    Shared.log("Info", "Rebuilding MarketSense PZS1 catalog (" .. rebuildReason .. ") from live item data.")
    Shared.debugLog("Active mods hash: " .. tostring(activeState.activeModsHash))

    if not Shared.hasEntries(generatedItems) then
        Shared.log("Warn", "Runtime catalog rebuild produced no live items. Retaining previous cache if available.")
        if type(previousCatalog) == "table" and type(previousCatalog.groups) == "table" and #previousCatalog.groups > 0 then
            local fallback = Catalog.populateCatalog(previousCatalog, activeState, {
                cacheOnly = true,
                stale = true,
            })
            Registry.state.loaded = false
            Registry.state.deferredRebuild = true
            return fallback, false
        end
        Registry.state.loaded = false
        Registry.state.deferredRebuild = true
        Registry.state.stale = true
        return Shared.buildEmptyCatalog(activeState, "runtime-rebuild-empty"), false
    end

    local mergedItems = generatedItems
    if type(previousCatalog) == "table" and type(previousCatalog.groups) == "table" and #previousCatalog.groups > 0 then
        mergedItems = Build.mergeStoredAndGenerated(IO.loadStoredItems(previousCatalog), generatedItems, activeState)
    end

    local grouped = Build.groupForWrite(mergedItems)
    if not Shared.hasEntries(grouped) then
        Shared.log("Warn", "Runtime catalog rebuild failed to group generated items.")
        if type(previousCatalog) == "table" and type(previousCatalog.groups) == "table" and #previousCatalog.groups > 0 then
            return Catalog.populateCatalog(previousCatalog, activeState, {
                cacheOnly = true,
                stale = true,
            }), false
        end
        return Shared.buildEmptyCatalog(activeState, "runtime-rebuild-grouping-failed"), false
    end

    local sourceManifestHash = Shared.buildSourceManifestHash(mergedItems, activeState)
    local catalogData = Build.writeCatalog(grouped, activeState, sourceManifestHash)
    if type(catalogData) ~= "table" or type(catalogData.groups) ~= "table" or #catalogData.groups == 0 then
        Shared.log("Warn", "Runtime catalog rebuild could not persist PZS1 shard. Retaining previous cache if available.")
        if type(previousCatalog) == "table" and type(previousCatalog.groups) == "table" and #previousCatalog.groups > 0 then
            return Catalog.populateCatalog(previousCatalog, activeState, {
                cacheOnly = true,
                stale = true,
            }), false
        end
        return Shared.buildEmptyCatalog(activeState, "runtime-rebuild-write-failed"), false
    end

    Registry.state.deferredRebuild = false
    Registry.state.stale = false
    Shared.log("Info", "Rebuilt MarketSense PZS1 catalog shard with "
        .. tostring(catalogData.itemTotal or 0) .. " items across "
        .. tostring(#catalogData.groups) .. " groups for "
        .. tostring(activeState.activeModsHash) .. ".")
    return Catalog.populateCatalog(catalogData, activeState, { cacheOnly = true }), true
end

local function removeRebuildHandler()
    local tickBus = PsychopatzCore and PsychopatzCore.TickBus or nil
    if tickBus and type(tickBus.Unsubscribe) == "function" then
        tickBus.Unsubscribe(REBUILD_TICK_ID)
    end
    local handler = Registry.state.rebuildHandler
    if handler and Events and Events.OnTick and type(Events.OnTick.Remove) == "function" then
        Events.OnTick.Remove(handler)
    end
    local pausedHandler = Registry.state.rebuildPausedHandler
    if pausedHandler and Events and Events.OnTickEvenPaused and type(Events.OnTickEvenPaused.Remove) == "function" then
        Events.OnTickEvenPaused.Remove(pausedHandler)
    end
    local feHandler = Registry.state.rebuildFEHandler
    if feHandler and Events and Events.OnFETick and type(Events.OnFETick.Remove) == "function" then
        Events.OnFETick.Remove(feHandler)
    end
    Registry.state.rebuildHandler = nil
    Registry.state.rebuildPausedHandler = nil
    Registry.state.rebuildFEHandler = nil
    Registry.state.rebuildScheduled = false
end

function Rebuild.cancelPendingRebuild()
    removeRebuildHandler()
    Registry.state.rebuildPending = false
    Registry.state.rebuildInProgress = false
    Registry.state.rebuildJob = nil
    Registry.state.rebuildReason = nil
    Registry.state.readyProbeCount = 0
    Registry.state.lastReadyItemCount = nil
end

function Rebuild.rebuildCache(reason)
    Rebuild.cancelPendingRebuild()
    prepareRebuild()
    local generatedItems = Build.collectGeneratedItems()
    local activeState = Shared.buildActiveModState()
    local previousCatalog = IO.loadCatalog()
    local result = persistGeneratedItems(generatedItems, reason, activeState, previousCatalog)
    return result
end

function Rebuild.getBuildProgress()
    local state = Registry.state or {}
    local job = state.rebuildJob
    local active = state.rebuildInProgress == true and type(job) == "table"
    local pending = state.rebuildPending == true
    local phase = active and tostring(job.phase or "items") or (pending and "waiting" or "idle")
    local total = active and (tonumber(job.total) or 0) or 0
    local processed = 0
    if active then
        if phase == "availability" and type(job.availabilityJob) == "table" then
            local aJob = job.availabilityJob
            local subPhase = tostring(aJob.phase or "items")
            if subPhase == "items" then
                processed = tonumber(aJob.index) or 0
                total = tonumber(aJob.total) or total
            elseif subPhase == "regularRecipes" and type(aJob.regularRecipeState) == "table" then
                phase = "availability:recipes"
                processed = tonumber(aJob.regularRecipeState.index) or 0
                total = tonumber(aJob.regularRecipeState.total) or 0
            elseif subPhase == "craftRecipes" and type(aJob.craftRecipeState) == "table" then
                phase = "availability:craft"
                processed = tonumber(aJob.craftRecipeState.index) or 0
                total = tonumber(aJob.craftRecipeState.total) or 0
            elseif subPhase == "evolvedRecipes" and type(aJob.evolvedRecipeState) == "table" then
                phase = "availability:evolved"
                processed = tonumber(aJob.evolvedRecipeState.index) or 0
                total = tonumber(aJob.evolvedRecipeState.total) or 0
            elseif subPhase == "runtimeSources" then
                phase = "availability:loot"
                processed = math.max(0, (tonumber(aJob.runtimeSourceIndex) or 1) - 1)
                total = 11
            else
                phase = "availability:" .. subPhase
                processed = tonumber(aJob.index) or 0
                total = tonumber(aJob.total) or total
            end
        else
            processed = tonumber(job.index) or 0
        end
    end
    local percent = 0
    if total > 0 then
        percent = math.max(0, math.min(100, math.floor((processed / total) * 100 + 0.5)))
    elseif not active and not pending and state.loaded == true then
        percent = 100
    end
    return {
        active = active,
        pending = pending,
        phase = phase,
        processed = processed,
        total = total,
        percent = percent,
        reason = state.rebuildReason,
    }
end

local function hasNonEmptyTable(tbl)
    if type(tbl) ~= "table" then return false end
    for _ in pairs(tbl) do return true end
    return false
end

local function lootDistributionsReady()
    local proc = _G.ProceduralDistributions
    if type(proc) == "table" and hasNonEmptyTable(proc.list) then
        return true
    end
    if hasNonEmptyTable(_G.SuburbsDistributions) then return true end
    if hasNonEmptyTable(_G.Distributions) then return true end
    return false
end

local function liveDataReady(isFrontEnd)
    local itemCount = Build.getLiveItemCount and Build.getLiveItemCount() or 0
    if itemCount <= 0 then
        Registry.state.readyProbeCount = 0
        Registry.state.lastReadyItemCount = nil
        return false
    end

    -- Never build on Main Menu (OnFETick) before PZ loads loot distributions.
    if isFrontEnd == true and not lootDistributionsReady() then
        Registry.state.readyProbeCount = 0
        return false
    end

    local manager = nil
    if type(getScriptManager) == "function" then
        manager = getScriptManager()
    end
    if not manager and ScriptManager and ScriptManager.instance then
        manager = ScriptManager.instance
    end
    local managerReady = manager ~= nil
        and (type(manager.getAllCraftRecipes) == "function"
            or type(manager.getAllRecipes) == "function")
    if not managerReady then
        Registry.state.readyProbeCount = 0
        return false
    end

    if Registry.state.lastReadyItemCount == itemCount then
        Registry.state.readyProbeCount = (Registry.state.readyProbeCount or 0) + 1
    else
        Registry.state.lastReadyItemCount = itemCount
        Registry.state.readyProbeCount = 1
    end

    return Registry.state.readyProbeCount >= Registry.REBUILD_READY_STABLE_TICKS
end

local function runScheduledRebuild(isFrontEnd)
    if not Registry.state.rebuildPending then
        removeRebuildHandler()
        return
    end

    if not Registry.state.rebuildInProgress then
        if not liveDataReady(isFrontEnd) then return end

        prepareRebuild()
        local allItems = Build.getLiveItems and Build.getLiveItems() or nil
        local job = Build.beginGeneration(allItems)
        if job.invalid then
            Registry.state.readyProbeCount = 0
            Registry.state.lastReadyItemCount = nil
            return
        end
        job.reason = Registry.state.rebuildReason or "deferred"
        job.activeState = Shared.buildActiveModState()
        job.previousCatalog = IO.loadCatalog()
        Registry.state.rebuildJob = job
        Registry.state.rebuildInProgress = true
        Shared.log("Info", "Started deferred MarketSense PZS1 rebuild ("
            .. tostring(job.reason) .. ", " .. tostring(job.total or 0)
            .. " live script items, mode=" .. (isFrontEnd and "OnFETick" or "OnTick") .. ").")
    end

    local job = Registry.state.rebuildJob
    local batchSize = isFrontEnd and (Registry.FE_REBUILD_ITEMS_PER_TICK or 64)
        or (Registry.REBUILD_ITEMS_PER_TICK or 32)
    local budgetMs = isFrontEnd and (Registry.FE_REBUILD_BUDGET_MS or 8)
        or (Registry.REBUILD_BUDGET_MS or 3)
    local done = Build.stepGeneration(job, batchSize, budgetMs)
    if not done then return end

    Registry.state.rebuildInProgress = false
    Registry.state.rebuildJob = nil
    local liveCount = Build.getLiveItemCount and Build.getLiveItemCount() or job.total
    if liveCount ~= job.total then
        Shared.log("Warn", "Discarding MarketSense catalog rebuild because live item count changed from "
            .. tostring(job.total) .. " to " .. tostring(liveCount) .. ".")
        Registry.state.rebuildPending = true
        Registry.state.deferredRebuild = true
        Registry.state.readyProbeCount = 0
        Registry.state.lastReadyItemCount = nil
        return
    end
    local catalog, success = persistGeneratedItems(
        job.generated,
        job.reason,
        Shared.buildActiveModState(),
        job.previousCatalog
    )

    if success then
        Registry.state.rebuildPending = false
        Registry.state.deferredRebuild = false
        Registry.state.rebuildReason = nil
        Registry.state.stale = false
        Shared.log("Info", "Completed deferred MarketSense PZS1 rebuild with "
            .. tostring(catalog and catalog.total or 0) .. " items.")
        removeRebuildHandler()
    else
        Registry.state.rebuildPending = true
        Registry.state.deferredRebuild = true
        Registry.state.readyProbeCount = 0
        Registry.state.lastReadyItemCount = nil
    end
end

function Rebuild.scheduleRebuild(reason)
    Registry.state.rebuildPending = true
    Registry.state.deferredRebuild = true
    Registry.state.rebuildReason = tostring(reason or "deferred")
    if Registry.state.rebuildScheduled then return true end

    local attached = false
    -- Attach OnFETick so cold-boot auto-population runs on Main Menu/Sandbox.
    if Events and Events.OnFETick and type(Events.OnFETick.Add) == "function" then
        local feHandler = function()
            runScheduledRebuild(true)
        end
        Registry.state.rebuildFEHandler = feHandler
        Events.OnFETick.Add(feHandler)
        attached = true
    end

    -- Prefer OnTickEvenPaused in-game so pausing while inspecting the catalog
    -- never freezes a cooperative rebuild (still strictly capped at 3 ms/frame).
    if Events and Events.OnTickEvenPaused and type(Events.OnTickEvenPaused.Add) == "function" then
        local pausedHandler = function()
            runScheduledRebuild(false)
        end
        Registry.state.rebuildPausedHandler = pausedHandler
        Events.OnTickEvenPaused.Add(pausedHandler)
        attached = true
    else
        local tickBus = PsychopatzCore and PsychopatzCore.TickBus or nil
        if tickBus and type(tickBus.Subscribe) == "function" then
            Registry.state.rebuildHandler = nil
            tickBus.Subscribe(REBUILD_TICK_ID, function()
                runScheduledRebuild(false)
            end, { priority = 180 })
            attached = true
        elseif Events and Events.OnTick and type(Events.OnTick.Add) == "function" then
            local handler = function()
                runScheduledRebuild(false)
            end
            Registry.state.rebuildHandler = handler
            Events.OnTick.Add(handler)
            attached = true
        end
    end

    if attached then
        Registry.state.rebuildScheduled = true
        return true
    end
    return false
end

return Rebuild
