-- MarketSense ItemsRegistry runtime facade and ensureLoaded coordinator.
local Shared = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_Shared"
local IO = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_IO"
local Catalog = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_RuntimeCatalog"
local Rebuild = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_RuntimeRebuild"

local Runtime = {}
local Registry = Shared.Registry

Runtime.refreshCatalogPrices = Catalog.refreshCatalogPrices
Runtime.loadCatalogFromCache = Catalog.loadCatalogFromCache
Runtime.rebuildCache = Rebuild.rebuildCache
Runtime.cancelPendingRebuild = Rebuild.cancelPendingRebuild
Runtime.getBuildProgress = Rebuild.getBuildProgress
Runtime.scheduleRebuild = Rebuild.scheduleRebuild

function Runtime.ensureLoaded(forceRebuild)
    if forceRebuild then
        Shared.log("Info", "Forced MarketSense PZS1 catalog rebuild requested.")
        return Runtime.rebuildCache("forced")
    end

    -- O(1) steady-state fast path when a real catalog is loaded.
    if Registry.state.loaded == true
        and type(Registry.state.catalog) == "table"
        and (tonumber(Registry.state.catalog.total) or 0) > 0
    then
        if Registry.state.appliedPricingRevision ~= Catalog.currentPricingRevision() then
            Runtime.refreshCatalogPrices()
        end
        if Registry.state.rebuildPending then
            Runtime.scheduleRebuild(Registry.state.rebuildReason or "deferred")
        end
        return Registry.state.catalog
    end

    if Registry.state.rebuildPending == true and Registry.state.rebuildScheduled == true
        and type(Registry.state.catalog) == "table"
    then
        return Registry.state.catalog
    end

    local activeState = Shared.buildActiveModState()
    local expectedIntrinsicHash = Shared.buildIntrinsicConfigHash()
    local catalogData = IO.loadCatalog()
    local valid, reason = IO.validateCatalog(catalogData, activeState, expectedIntrinsicHash)
    if valid then
        Shared.debugLog("MarketSense PZS1 catalog valid; loading from " .. Registry.OUTPUT_HINT)
        local rebuilding = Registry.state.rebuildPending == true
        if not rebuilding then
            Registry.state.deferredRebuild = false
            Registry.state.stale = false
        end
        local catalog = Catalog.populateCatalog(catalogData, activeState, {
            cacheOnly = true,
            stale = rebuilding,
        })
        if rebuilding then Runtime.scheduleRebuild(Registry.state.rebuildReason or "deferred") end
        return catalog
    end

    if reason == "mods" then
        local addedMods, removedMods = Shared.diffActiveMods(
            catalogData and catalogData.activeMods or {}, activeState.activeMods
        )
        local parts = {}
        if #addedMods > 0 then
            parts[#parts + 1] = "new mods found: " .. table.concat(addedMods, ", ")
        end
        if #removedMods > 0 then
            parts[#parts + 1] = "removed mods: " .. table.concat(removedMods, ", ")
        end
        local extra = #parts > 0 and (" | " .. table.concat(parts, " | ")) or ""
        Shared.log("Warn", "MarketSense catalog invalidated by active mod change; scheduling runtime rebuild." .. extra)
    else
        Shared.log("Warn", "MarketSense catalog invalidated (" .. tostring(reason) .. "); scheduling a nonblocking rebuild.")
    end

    if type(catalogData) == "table" and type(catalogData.groups) == "table" and #catalogData.groups > 0 then
        Catalog.populateCatalog(catalogData, activeState, {
            cacheOnly = true,
            stale = true,
        })
    else
        Registry.state.catalog = Shared.buildEmptyCatalog(activeState, "runtime-cache-pending")
        Registry.state.loaded = false
        Registry.state.activeModsHash = activeState.activeModsHash
        Registry.state.intrinsicConfigHash = expectedIntrinsicHash
        Registry.state.appliedPricingRevision = Catalog.currentPricingRevision()
        Registry.state.stale = true
    end

    Runtime.scheduleRebuild(reason or "invalid-cache")
    return Registry.state.catalog
end

return Runtime
