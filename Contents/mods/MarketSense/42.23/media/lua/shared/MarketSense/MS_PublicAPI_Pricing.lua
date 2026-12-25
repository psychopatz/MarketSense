-- MarketSense PublicAPI pricing cache, fast instance pricing, and tag lookups.
local PublicPricing = {}

local EXPECTED_FLUID_CACHE = {}

local function safeMethod(obj, name)
    local fn = obj and obj[name]
    if type(fn) ~= "function" then return nil end
    local ok, val = pcall(fn, obj)
    if not ok then return nil end
    return val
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

function PublicPricing.getLiveCatalogEntry(fullType)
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

function PublicPricing.invalidatePricingViews(Cache)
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

local function tryFastInstancePrice(fullType, inventoryItem)
    local entry = PublicPricing.getLiveCatalogEntry(fullType)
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
                        -- Refilled with a different fluid than catalog default.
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
            -- Empty-container catalog item now holds a live fluid; run full evaluator.
            return nil
        end
    end

    local factor = 1.0

    local condMax = tonumber(safeMethod(inventoryItem, "getConditionMax"))
    local cond = tonumber(safeMethod(inventoryItem, "getCondition"))
    if condMax and condMax > 0 and cond ~= nil and cond < condMax then
        local ratio = math.max(0.05, math.min(1.0, cond / condMax))
        factor = factor * (1.0 - ((1.0 - ratio) * impact))
    end

    local usedDelta = tonumber(safeMethod(inventoryItem, "getCurrentUsesFloat"))
        or tonumber(safeMethod(inventoryItem, "getUsedDelta"))
    if usedDelta ~= nil and usedDelta >= 0 and usedDelta < 0.999 then
        local ratio = math.max(0.05, math.min(1.0, usedDelta))
        factor = factor * (1.0 - ((1.0 - ratio) * impact))
    end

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

function PublicPricing.attach(API, deps)
    local PropReader = deps.PropReader
    local Cache = deps.Cache
    local Pricing = deps.Pricing

    local function getCachedPriceDetails(fullType, withAudit, source)
        if type(fullType) ~= "string" or fullType == "" then
            return nil
        end
        local cached = Cache.getDetails(fullType)
        if cached and (withAudit ~= true or type(cached.balanceAudit) == "table") then
            return cached
        end

        -- Use already-finalized live catalog row for normal definition pricing;
        -- keep audit/debug requests on the live evaluator for full evidence.
        if source == nil and withAudit ~= true then
            local snapshot = PublicPricing.getLiveCatalogEntry(fullType)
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
        local entry = PublicPricing.getLiveCatalogEntry(fullType)
        if type(entry) == "table" and tonumber(entry.price) ~= nil then
            return tonumber(entry.price)
        end
        return (API.GetPriceDetails(fullType) or {}).price or 0
    end

    function API.GetStockRange(fullType)
        local entry = PublicPricing.getLiveCatalogEntry(fullType)
        if type(entry) == "table" and type(entry.stock) == "table" then
            return {
                min = tonumber(entry.stock.min) or 0,
                max = tonumber(entry.stock.max) or 0,
            }
        end
        return (API.GetPriceDetails(fullType) or {}).stock or { min = 0, max = 0 }
    end

    function API.GetTags(fullType)
        local entry = PublicPricing.getLiveCatalogEntry(fullType)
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

    function API.GetYieldResolution(fullType)
        if type(fullType) ~= "string" or fullType == "" then
            return nil
        end
        local context = PropReader.buildContext(fullType)
        return MarketSense.YieldResolver and MarketSense.YieldResolver.resolve(context) or nil
    end
end

return PublicPricing
