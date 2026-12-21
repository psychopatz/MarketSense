require "MarketSense/MS_Debug"
require "MarketSense/MS_ItemsRegistry"
require "MarketSense/MS_RuntimeRules"
require "MarketSense/Pricing/MS_MarketModifiers"
local PolicySchema = require "MarketSense/Policy/MS_PolicySchema"
local PolicyStore = require "MarketSense/Policy/MS_PolicyStore"
local PolicyEngine = require "MarketSense/Policy/MS_PolicyEngine"

MarketSense = MarketSense or {}

local PropReader   = MarketSense.PropertyReader
local Cache        = MarketSense.RuntimeCache
local StaticCatalog = MarketSense.StaticCatalog
local Pricing      = MarketSense.Pricing
local Stock        = MarketSense.Stock
local TagUtils     = MarketSense.TagUtils
local RuntimeRules = MarketSense.RuntimeRules
local MarketModifiers = MarketSense.MarketModifiers

local function invalidatePricingViews()
    local cfg = MarketSense.ItemRuntimeConfig
    if type(cfg) == "table" then
        cfg.pricingRevision = (tonumber(cfg.pricingRevision) or 0) + 1
    end
    Cache.clear()
    if MarketSense.ItemsRegistry and MarketSense.ItemsRegistry.state then
        MarketSense.ItemsRegistry.state.appliedPricingRevision = nil
        MarketSense.ItemsRegistry.state.knownSnapshot = nil
    end
end
local API           = MarketSense

local function getLiveCatalogEntry(fullType)
    if type(fullType) ~= "string" or fullType == "" then return nil end
    local registry = MarketSense.ItemsRegistry
    if not registry then return nil end
    local state = registry.state
    if state and not state.loaded and type(registry.ensureLoaded) == "function" then
        registry.ensureLoaded(false)
        state = registry.state
    end
    if not state or state.stale == true then return nil end
    if type(registry.getRaw) == "function" then
        return registry.getRaw(fullType)
    end
    if type(registry.get) == "function" then
        return registry.get(fullType)
    end
    return nil
end

local function descriptorValues(tags, prefix)
    local values = {}
    local marker = tostring(prefix or "") .. "."
    for _, tag in ipairs(tags or {}) do
        local text = tostring(tag or "")
        if string.sub(text, 1, #marker) == marker then
            values[#values + 1] = string.sub(text, #marker + 1)
        end
    end
    return values
end

-- Stable semantic interface for future consumers.  This returns the
-- world-object analysis without exposing or changing PZ's native item
-- category fields.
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

local function getCachedPriceDetails(fullType, withAudit, source)
    if type(fullType) ~= "string" or fullType == "" then
        return nil
    end
    local cached = Cache.getDetails(fullType)
    if cached and (withAudit ~= true or type(cached.balanceAudit) == "table") then
        return cached
    end

    -- Normal definition pricing uses the already-finalized live catalog row
    -- (kept current by Registry.refreshCatalogPrices) without deep-copying or
    -- running PropertyReader/AutoTag/YieldResolver. Audit/debug requests retain
    -- the live evaluator so they expose complete evidence.
    if source == nil and withAudit ~= true then
        local snapshot = getLiveCatalogEntry(fullType)
        if type(snapshot) == "table" and tonumber(snapshot.price) ~= nil and tonumber(snapshot.price) > 0 then
            local details = {
                fullType = snapshot.fullType or fullType,
                item = snapshot.fullType or fullType,
                moduleName = snapshot.moduleName,
                typeName = snapshot.typeName,
                sourceModId = snapshot.sourceModId,
                sourceModName = snapshot.sourceModName,
                category = snapshot.category or "Misc",
                primary = snapshot.primary or "Misc",
                subcategory = snapshot.subcategory or "General",
                leaf = snapshot.leaf or snapshot.primary or "Misc",
                primaryPrefix = snapshot.primaryPrefix,
                tags = snapshot.tags or {},
                expandedTags = snapshot.expandedTags or snapshot.tags or {},
                intrinsicScore = snapshot.intrinsicScore,
                basePrice = snapshot.basePrice or snapshot.intrinsicScore,
                rawScore = snapshot.rawScore or snapshot.intrinsicScore,
                price = tonumber(snapshot.price),
                stock = snapshot.stock or snapshot.stockRange or { min = 0, max = 0 },
                source = snapshot.pricingSource or snapshot.source or "intrinsic-cache",
            }
            return Cache.setDetails(fullType, details, true)
        elseif type(snapshot) == "table" and snapshot.intrinsicScore ~= nil
            and type(Pricing.finalizeIntrinsicSnapshot) == "function"
        then
            local details = Pricing.finalizeIntrinsicSnapshot(snapshot, false)
            if type(details) == "table" then
                return Cache.setDetails(fullType, details, true)
            end
        end
    end

    Cache.recordEvaluation()
    local details = Pricing.calculateDetails(source or fullType, withAudit)
    if type(details) ~= "table" then
        Cache.recordFailure()
        return nil
    end

    return Cache.setDetails(fullType, details, true)
end

function API.GetPriceDetails(fullType, withAudit)
    return getCachedPriceDetails(fullType, withAudit)
end

function API.GetPriceDetailsForContext(context, withAudit)
    if type(context) ~= "table" then return nil end
    return getCachedPriceDetails(context.fullType, withAudit, context)
end

local function safeMethod(obj, name)
    local fn = obj and obj[name]
    if type(fn) ~= "function" then return nil end
    local ok, val = pcall(fn, obj)
    if not ok then return nil end
    return val
end

local function cachedVesselValue(entry)
    local vp = MarketSense and MarketSense.VesselPricing or nil
    if type(entry) ~= "table" or type(entry.vesselPricing) ~= "table" then
        return 0
    end
    if vp and type(vp.calculateCached) == "function" then
        local resolved = vp.calculateCached(entry, entry)
        if type(resolved) == "table" and tonumber(resolved.value) then
            return math.max(0, tonumber(resolved.value) or 0)
        end
    end
    return 0
end

local EXPECTED_FLUID_CACHE = {}

local function expectedCatalogFluidType(fullType)
    local cached = EXPECTED_FLUID_CACHE[fullType]
    if cached ~= nil then return cached ~= false and cached or nil end
    local resolved = false
    if ComponentType ~= nil and ComponentType.FluidContainer ~= nil
        and MarketSense.Core and type(MarketSense.Core.findScriptItem) == "function"
    then
        local scriptItem = MarketSense.Core.findScriptItem(fullType)
        local comp = scriptItem and MarketSense.Core.safeCall(
            scriptItem, "getComponentScriptFor", nil, ComponentType.FluidContainer
        ) or nil
        if comp and MarketSense.Core.safeBoolean(comp, "isInitialFluidsIsRandom", false) ~= true then
            local initialFluids = MarketSense.Core.safeCall(comp, "getInitialFluids", nil)
            if initialFluids and type(initialFluids.size) == "function" and initialFluids:size() == 1 then
                local firstScript = initialFluids:get(0)
                local firstFluid = firstScript and MarketSense.Core.safeCall(firstScript, "getFluid", nil) or nil
                local fStr = firstFluid and (
                    MarketSense.Core.safeString(firstFluid, "getFluidTypeString", "")
                ) or ""
                if fStr ~= "" then resolved = fStr end
            end
        end
    end
    EXPECTED_FLUID_CACHE[fullType] = resolved
    return resolved ~= false and resolved or nil
end

local function tryFastInstancePrice(fullType, inventoryItem)
    local entry = getLiveCatalogEntry(fullType)
    if type(entry) ~= "table" or tonumber(entry.price) == nil then
        return nil
    end

    local basePrice = tonumber(entry.price) or 0
    if basePrice <= 0 then return 0 end

    local cfg = MarketSense.ItemRuntimeConfig
    local impact = tonumber(cfg and cfg.pricing and cfg.pricing.conditionImpactMultiplier) or 1.0
    local minPrice = tonumber(cfg and cfg.pricing and cfg.pricing.minPrice) or 1
    local vesselFloor = cachedVesselValue(entry)

    local fluidContainer = safeMethod(inventoryItem, "getFluidContainer")
    if fluidContainer ~= nil then
        local isEmpty = safeMethod(fluidContainer, "isEmpty") == true
        local amount = tonumber(safeMethod(fluidContainer, "getAmount"))
        local capacity = tonumber(safeMethod(fluidContainer, "getCapacity"))
        local isLiquidCatalog = entry.isActualLiquid == true
            or entry.category == "Liquid"
            or entry.category == "Beverage"
        if isLiquidCatalog then
            local hasFluid = not isEmpty and (amount == nil or amount > 0.0001)
            if hasFluid then
                if safeMethod(fluidContainer, "isMixture") == true then
                    return nil
                end
                local expectedFluid = expectedCatalogFluidType(fullType)
                if expectedFluid ~= nil then
                    local liveFluid = safeMethod(fluidContainer, "getPrimaryFluid")
                    local liveType = liveFluid and safeMethod(liveFluid, "getFluidTypeString") or nil
                    if type(liveType) == "string" and liveType ~= "" and liveType ~= expectedFluid then
                        -- Refilled with a different fluid than the catalog default;
                        -- fall back to live fluid pricing.
                        return nil
                    end
                end
            end
            local fillRatio = 1.0
            if not hasFluid then
                fillRatio = 0.0
            elseif capacity and capacity > 0 and amount ~= nil then
                fillRatio = math.max(0.0, math.min(1.0, amount / capacity))
            end
            local contentBase = math.max(0, basePrice - vesselFloor)
            local contentFactor = fillRatio
            if safeMethod(fluidContainer, "isTainted") == true
                or safeMethod(inventoryItem, "isPoison") == true
            then
                contentFactor = contentFactor * 0.15
            end
            local working = vesselFloor + (contentBase * contentFactor)
            return math.max(minPrice, math.floor(working + 0.5))
        elseif not isEmpty and amount ~= nil and amount > 0.0001 then
            -- An empty-container catalog item now holds a live fluid; let the
            -- full evaluator price its current fluid contents.
            return nil
        end
    elseif entry.isActualLiquid == true
        or entry.category == "Liquid"
        or entry.category == "Beverage"
    then
        -- Non-FluidContainer beverage/liquid (e.g. drainable): scale by uses below.
    end

    local factor = 1.0

    -- Condition scaling (weapons, tools, clothing, etc.)
    local condMax = tonumber(safeMethod(inventoryItem, "getConditionMax"))
    local cond = tonumber(safeMethod(inventoryItem, "getCondition"))
    if condMax and condMax > 0 and cond ~= nil and cond < condMax then
        local ratio = math.max(0.05, math.min(1.0, cond / condMax))
        factor = factor * (1.0 - ((1.0 - ratio) * impact))
    end

    -- Drainable / partial uses scaling
    local usedDelta = tonumber(safeMethod(inventoryItem, "getCurrentUsesFloat"))
        or tonumber(safeMethod(inventoryItem, "getUsedDelta"))
    if usedDelta ~= nil and usedDelta >= 0 and usedDelta < 0.999 then
        local ratio = math.max(0.05, math.min(1.0, usedDelta))
        factor = factor * (1.0 - ((1.0 - ratio) * impact))
    end

    -- Perishable food rotten/stale penalty
    if safeMethod(inventoryItem, "isRotten") == true then
        factor = factor * math.max(0.05, 1.0 - (0.85 * impact))
    elseif safeMethod(inventoryItem, "isFresh") == false and entry.category == "Food" then
        factor = factor * math.max(0.10, 1.0 - (0.35 * impact))
    end

    factor = math.max(0.05, math.min(1.5, factor))
    local scaled
    if vesselFloor > 0 and basePrice > vesselFloor then
        scaled = vesselFloor + ((basePrice - vesselFloor) * factor)
    else
        scaled = basePrice * factor
    end
    return math.max(minPrice, math.floor(scaled + 0.5))
end

-- Evaluate a concrete InventoryItem without contaminating the definition
-- cache. Static catalog prices remain deterministic; this method applies
-- instance state such as current condition to the same Lua price model.
function API.GetPriceDetailsForInstance(fullType, inventoryItem, withAudit)
    if type(fullType) ~= "string" or fullType == "" or inventoryItem == nil then
        return nil
    end
    if withAudit ~= true then
        local fastPrice = tryFastInstancePrice(fullType, inventoryItem)
        if fastPrice ~= nil then
            if Cache.recordInstanceRequest then
                Cache.recordInstanceRequest()
            end
            return {
                fullType = fullType,
                price = fastPrice,
                source = "fast-instance",
            }
        end
    end
    if Cache.recordInstanceRequest then
        Cache.recordInstanceRequest()
    end
    return Pricing.calculateDetails(
        fullType,
        withAudit == true,
        inventoryItem,
        withAudit ~= true and { allowColdIndex = false } or nil
    )
end

function API.GetPriceForInstance(fullType, inventoryItem)
    if type(fullType) ~= "string" or fullType == "" or inventoryItem == nil then
        return 0
    end
    local fastPrice = tryFastInstancePrice(fullType, inventoryItem)
    if fastPrice ~= nil then
        if Cache.recordInstanceRequest then
            Cache.recordInstanceRequest()
        end
        return fastPrice
    end
    local details = API.GetPriceDetailsForInstance(fullType, inventoryItem, false)
    return details and details.price or 0
end

function API.GetPrice(fullType, inventoryItem)
    if inventoryItem ~= nil then
        return API.GetPriceForInstance(fullType, inventoryItem)
    end
    local entry = getLiveCatalogEntry(fullType)
    if type(entry) == "table" and tonumber(entry.price) ~= nil then
        return tonumber(entry.price)
    end
    return (API.GetPriceDetails(fullType) or {}).price or 0
end

function API.GetStockRange(fullType)
    local entry = getLiveCatalogEntry(fullType)
    if type(entry) == "table" and type(entry.stock) == "table" then
        return {
            min = tonumber(entry.stock.min) or 0,
            max = tonumber(entry.stock.max) or 0,
        }
    end
    return (API.GetPriceDetails(fullType) or {}).stock or { min = 0, max = 0 }
end

function API.GetTags(fullType)
    local entry = getLiveCatalogEntry(fullType)
    if type(entry) == "table" then
        return {
            primary      = entry.primary,
            category     = entry.category,
            tags         = entry.tags,
            expandedTags = entry.expandedTags,
            themes       = descriptorValues(entry.expandedTags, "Theme"),
        }
    end
    local details = API.GetPriceDetails(fullType) or {}
    return {
        primary      = details.primary,
        category     = details.category,
        tags         = details.tags,
        expandedTags = details.expandedTags,
        themes       = descriptorValues(details.expandedTags, "Theme"),
        descriptorEvidence = details.descriptorEvidence,
        rarityEvidence = details.rarityEvidence,
        weaponEvidence = details.weaponEvidence,
    }
end

-- Expose recipe-yield evidence separately from price details so tooling can
-- inspect exact, heuristic, ambiguous, and unresolved bundle matches.
function API.GetYieldResolution(fullType)
    if type(fullType) ~= "string" or fullType == "" then
        return nil
    end
    local context = PropReader.buildContext(fullType)
    return MarketSense.YieldResolver and MarketSense.YieldResolver.resolve(context) or nil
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

-- Queue definition-level pricing requests across ticks. Project Zomboid Lua
-- is single-threaded, so this is cooperative batching rather than unsafe Lua
-- threads. Duplicate types in one or many queued requests share the cache.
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
    -- Do NOT cancel an in-flight PZS1 catalog auto-populate on OnMainMenuEnter:
    -- PZ fires OnGameBoot -> OnMainMenuEnter at startup, and the catalog shard
    -- is mod-list-scoped rather than save-scoped.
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
        -- Consumer callbacks are outside MarketSense; isolate them so one
        -- third-party handler cannot abort the request queue.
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

function API.GetRuntimeRules()
    return RuntimeRules and RuntimeRules.getRules and RuntimeRules.getRules() or {}
end

function API.GetPolicy()
    return PolicyEngine.GetActivePolicy()
end

function API.GetPolicyRevision()
    return PolicyEngine.GetRevision()
end

function API.GetPolicyFingerprint()
    return PolicyEngine.GetFingerprint()
end

function API.ApplyPolicy(policy, options)
    return PolicyEngine.ApplyPolicy(policy, options)
end

function API.ResetPolicy(options)
    return PolicyEngine.ResetPolicy(options)
end

function API.ExportPolicyShareCode(policy)
    return PolicySchema.EncodeShareCode(policy or PolicyEngine.GetActivePolicy())
end

function API.ImportPolicyShareCode(shareCode, applyNow)
    local decoded, err, warnings = PolicySchema.DecodeShareCode(shareCode)
    if not decoded then return nil, err end
    if applyNow == true then
        PolicyEngine.ApplyPolicy(decoded)
    end
    return decoded, nil, warnings
end

function API.PreviewPolicyForItem(fullType, draftPolicy)
    local entry = getLiveCatalogEntry(fullType)
    if not entry then return nil, "item_not_found" end
    return PolicyEngine.PreviewEntry(entry, draftPolicy)
end

function API.SavePreset(name, policy)
    return PolicyStore.SavePreset(name, policy or PolicyEngine.GetActivePolicy())
end

function API.LoadPreset(slugOrName)
    return PolicyStore.LoadPreset(slugOrName)
end

function API.ListPresets()
    return PolicyStore.ListPresets()
end

function API.DeletePreset(slugOrName)
    return PolicyStore.DeletePreset(slugOrName)
end

-- Extension hooks for other mods. These affect lazy pricing immediately and
-- invalidate materialized details so a registered special item cannot retain
-- an earlier price.
function API.RegisterMarketTagModifier(tag, rule)
    if not MarketModifiers or type(MarketModifiers.registerTag) ~= "function" then
        return nil
    end
    local result = MarketModifiers.registerTag(tag, rule)
    invalidatePricingViews()
    return result
end

function API.RegisterMarketCategoryModifier(category, rule)
    if not MarketModifiers or type(MarketModifiers.registerCategory) ~= "function" then
        return nil
    end
    local result = MarketModifiers.registerCategory(category, rule)
    invalidatePricingViews()
    return result
end

function API.RegisterMarketSubcategoryModifier(subcategory, rule)
    if not MarketModifiers or type(MarketModifiers.registerSubcategory) ~= "function" then
        return nil
    end
    local result = MarketModifiers.registerSubcategory(subcategory, rule)
    invalidatePricingViews()
    return result
end

function API.RegisterMarketItemModifier(fullType, rule)
    if not MarketModifiers or type(MarketModifiers.registerItem) ~= "function" then
        return nil
    end
    local result = MarketModifiers.registerItem(fullType, rule)
    invalidatePricingViews()
    return result
end

function API.ApplyRuntimeRule(ruleTable)
    if RuntimeRules and RuntimeRules.apply then
        local applied = RuntimeRules.apply(ruleTable)
        if applied then
            -- Runtime rules change both lazy details and the materialized
            -- registry. Drop both views so callers cannot observe stale data.
            Cache.clear()
            if MarketSense.ItemsRegistry and MarketSense.ItemsRegistry.state then
                MarketSense.ItemsRegistry.state.loaded = false
                MarketSense.ItemsRegistry.state.catalog = nil
                MarketSense.ItemsRegistry.state.knownSnapshot = nil
                MarketSense.ItemsRegistry.state.rebuildPending = true
                MarketSense.ItemsRegistry.state.deferredRebuild = true
                MarketSense.ItemsRegistry.state.rebuildReason = "runtime-rule-change"
            end
            if MarketSense.Config then
                MarketSense.Config.MasterList = {}
            end
            if MarketSense.ItemsRegistry
                and type(MarketSense.ItemsRegistry.scheduleRebuild) == "function"
            then
                MarketSense.ItemsRegistry.scheduleRebuild("runtime-rule-change")
            end
        end
        return applied
    end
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
