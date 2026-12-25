-- MarketSense PublicAPI facade, request queue, session lifecycle, and catalog queries.
require "MarketSense/MS_Debug"
require "MarketSense/MS_ModHints"
local ModOriginResolver = require "MarketSense/MS_ModOriginResolver"
require "MarketSense/MS_ItemsRegistry"
require "MarketSense/MS_RuntimeRules"
require "MarketSense/Pricing/MS_MarketModifiers"
local PolicyEngine = require "MarketSense/Policy/MS_PolicyEngine"
local PublicPricing = require "MarketSense/MS_PublicAPI_Pricing"
local PublicPolicy = require "MarketSense/MS_PublicAPI_Policy"

MarketSense = MarketSense or {}

local PropReader      = MarketSense.PropertyReader
local Cache           = MarketSense.RuntimeCache
local Pricing         = MarketSense.Pricing
local RuntimeRules    = MarketSense.RuntimeRules
local MarketModifiers = MarketSense.MarketModifiers
local API             = MarketSense

PublicPricing.attach(API, {
    PropReader = PropReader,
    Cache = Cache,
    Pricing = Pricing,
})

PublicPolicy.attach(API, {
    Cache = Cache,
    RuntimeRules = RuntimeRules,
    MarketModifiers = MarketModifiers,
    getLiveCatalogEntry = PublicPricing.getLiveCatalogEntry,
    invalidatePricingViews = PublicPricing.invalidatePricingViews,
})

-- Stable semantic interface returning world-object analysis without changing
-- PZ's native item category fields.
function MarketSense.GetItemCapabilities(fullType)
    local ctx = PropReader.buildContext(fullType)
    return {
        fullType = ctx.fullType,
        worldObjectEvidence = ctx.worldObjectEvidence,
        capabilities = ctx.capabilities,
        requirements = ctx.capabilityRequirements,
        evidence = ctx.capabilityEvidence,
    }
end

function API.RegenerateItemRegistry()
    if MarketSense.ItemsRegistry and MarketSense.ItemsRegistry.regenerate then
        return MarketSense.ItemsRegistry.regenerate()
    end
end

function API.EnsureRuntimeRegistryLoaded(forceRebuild)
    if MarketSense.ItemsRegistry and MarketSense.ItemsRegistry.ensureLoaded then
        return MarketSense.ItemsRegistry.ensureLoaded(forceRebuild == true)
    end
end

function API.ClearRuntimeCache()
    Cache.clear()
end

-- Cooperative tick-batched queue for definition-level pricing requests.
local requestQueue = MarketSense._priceRequestQueue or {
    nextId = 0,
    requests = {},
    handler = nil,
}
MarketSense._priceRequestQueue = requestQueue

local QUEUE_TICK_ID = "marketsense.price_request_queue"

local function stopRequestQueue()
    local tickBus = PsychopatzCore and PsychopatzCore.TickBus or nil
    if tickBus and type(tickBus.Unsubscribe) == "function" then
        tickBus.Unsubscribe(QUEUE_TICK_ID)
    end
    if requestQueue.handler and Events and Events.OnTick
        and type(Events.OnTick.Remove) == "function" then
        Events.OnTick.Remove(requestQueue.handler)
    end
    requestQueue.handler = nil
    requestQueue.tickBusActive = false
end

function API.RefreshSandboxPolicy()
    if PolicyEngine and type(PolicyEngine.ApplyPolicy) == "function" then
        PolicyEngine.ApplyPolicy(PolicyEngine.GetActivePolicy())
        return true
    end
    if MarketSense.Config and type(MarketSense.Config.applySandboxOptions) == "function" then
        MarketSense.Config.applySandboxOptions()
    end
    Cache.clear()
    if MarketSense.ItemsRegistry and type(MarketSense.ItemsRegistry.refreshCatalogPrices) == "function" then
        MarketSense.ItemsRegistry.refreshCatalogPrices()
    end
    return true
end

function API.ResetSessionState()
    stopRequestQueue()
    requestQueue.requests = {}
    -- Do NOT cancel an in-flight PZS1 catalog auto-populate on OnMainMenuEnter.
    if PolicyEngine and type(PolicyEngine.ResetPolicy) == "function" then
        PolicyEngine.ResetPolicy({ skipCatalogRefresh = true })
    end
    Cache.clear()
    if MarketSense.YieldResolver and type(MarketSense.YieldResolver.clear) == "function" then
        MarketSense.YieldResolver.clear()
    end
    if MarketSense.EconomyStudioWindow and MarketSense.EconomyStudioWindow.instance then
        pcall(function()
            MarketSense.EconomyStudioWindow.instance:close()
        end)
        MarketSense.EconomyStudioWindow.instance = nil
    end
    if MarketSense.ItemCatalogDebugWindow and MarketSense.ItemCatalogDebugWindow.instance then
        pcall(function()
            MarketSense.ItemCatalogDebugWindow.instance:close()
        end)
        MarketSense.ItemCatalogDebugWindow.instance = nil
    end
    return true
end

local function processRequestQueue()
    local request = requestQueue.requests[1]
    if not request then
        stopRequestQueue()
        return
    end

    local processed = 0
    local startedAt = nil
    if type(getTimestampMs) == "function" then
        startedAt = tonumber(getTimestampMs())
    end
    while request.index <= #request.types and processed < 8 do
        local fullType = request.types[request.index]
        request.index = request.index + 1
        processed = processed + 1
        if Cache.recordQueuedItem then
            Cache.recordQueuedItem()
        end
        request.results[fullType] = API.GetPriceDetails(fullType, request.withAudit)
        if startedAt and type(getTimestampMs) == "function" then
            local now = tonumber(getTimestampMs())
            if now and now - startedAt >= 2 then break end
        end
    end

    if request.index <= #request.types then return end
    table.remove(requestQueue.requests, 1)
    request.done = true
    if type(request.callback) == "function" then
        pcall(request.callback, request.results, request)
    end
end

function API.RequestPriceDetails(fullTypes, callback, withAudit)
    if type(fullTypes) ~= "table" then return nil end

    local types = {}
    local seen = {}
    for _, fullType in ipairs(fullTypes) do
        if type(fullType) == "string" and fullType ~= "" and not seen[fullType] then
            seen[fullType] = true
            types[#types + 1] = fullType
        end
    end

    requestQueue.nextId = requestQueue.nextId + 1
    local request = {
        id = requestQueue.nextId,
        types = types,
        index = 1,
        results = {},
        callback = callback,
        withAudit = withAudit == true,
        done = false,
    }
    requestQueue.requests[#requestQueue.requests + 1] = request

    local tickBus = PsychopatzCore and PsychopatzCore.TickBus or nil
    if tickBus and type(tickBus.Subscribe) == "function" then
        if not requestQueue.tickBusActive then
            requestQueue.tickBusActive = true
            tickBus.Subscribe(QUEUE_TICK_ID, processRequestQueue, { priority = 185 })
        end
    elseif not requestQueue.handler and Events and Events.OnTick
        and type(Events.OnTick.Add) == "function" then
        requestQueue.handler = processRequestQueue
        Events.OnTick.Add(requestQueue.handler)
    elseif not requestQueue.handler then
        while not request.done do processRequestQueue() end
    end
    return request
end

function API.GetRegistryDetails(fullType)
    if MarketSense.ItemsRegistry and MarketSense.ItemsRegistry.get then
        return MarketSense.ItemsRegistry.get(fullType)
    end
    return nil
end

function API.GetCatalogRevision()
    local registry = MarketSense.ItemsRegistry
    if registry and type(registry.getQueryRevision) == "function" then
        return registry.getQueryRevision()
    end
    return math.max(0, math.floor(tonumber(
        MarketSense.Config and MarketSense.Config.ItemRegistryRevision
    ) or 0))
end

function API.GetPricingRevision()
    return math.max(0, math.floor(tonumber(
        MarketSense.ItemRuntimeConfig
            and MarketSense.ItemRuntimeConfig.pricingRevision
    ) or 0))
end

function API.IsCatalogReady()
    local registry = MarketSense.ItemsRegistry
    return registry
        and type(registry.isQueryReady) == "function"
        and registry.isQueryReady() == true
        or false
end

function API.GetCatalogBuildProgress()
    local registry = MarketSense.ItemsRegistry
    if registry and type(registry.getBuildProgress) == "function" then
        return registry.getBuildProgress()
    end
    return { active = false, pending = false, phase = "idle", processed = 0, total = 0, percent = 0 }
end

function API.GetCatalogMods()
    local registry = MarketSense.ItemsRegistry
    local state = registry and registry.state or nil
    local catalog = state and state.catalog or nil
    if type(catalog) == "table" and type(catalog.mods) == "table" then
        return catalog.mods
    end
    return {}
end

function API.GetCatalogModsSorted()
    return ModOriginResolver.sortedModList(API.GetCatalogMods())
end

function API.GetCatalogItem(fullType, options)
    local registry = MarketSense.ItemsRegistry
    if not registry or type(registry.getQueryItem) ~= "function" then
        return nil, "catalog_query_unavailable"
    end
    return registry.getQueryItem(fullType, options)
end

function API.QueryItems(options)
    local registry = MarketSense.ItemsRegistry
    if not registry or type(registry.queryItems) ~= "function" then
        return {}, "catalog_query_unavailable"
    end
    return registry.queryItems(options)
end

function API.SampleItems(options)
    local registry = MarketSense.ItemsRegistry
    if not registry or type(registry.sampleItems) ~= "function" then
        return {}, "catalog_sample_unavailable"
    end
    return registry.sampleItems(options)
end

function API.GetAllKnownItems()
    if MarketSense.ItemsRegistry and MarketSense.ItemsRegistry.getAllKnown then
        return MarketSense.ItemsRegistry.getAllKnown()
    end
    return {}
end

function API.GetItemAvailability(fullType)
    if MarketSense.ItemsRegistry and MarketSense.ItemsRegistry.getAvailability then
        return MarketSense.ItemsRegistry.getAvailability(fullType)
    end
    return nil
end

function API.GetItemAvailabilitySummary()
    if MarketSense.ItemsRegistry and MarketSense.ItemsRegistry.getAvailabilitySummary then
        return MarketSense.ItemsRegistry.getAvailabilitySummary()
    end
    return {}
end

function API.IsRuntimeDebugEnabled()
    return API.IsItemRuntimeDebugEnabled and API.IsItemRuntimeDebugEnabled() or false
end

function API.ExportLiveParitySnapshot()
    local okMod, exporter = pcall(require, "MarketSense/MS_ParityExport")
    if not okMod or type(exporter) ~= "table" or type(exporter.WriteSnapshot) ~= "function" then
        return false, "parity_export_unavailable"
    end
    return exporter.WriteSnapshot()
end

return API
