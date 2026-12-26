-- MarketSense ItemsRegistry runtime override application and live catalog entry builder.
local Shared = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_Shared"
local Availability = require "MarketSense/MS_ItemAvailability"
local ModOriginResolver = require "MarketSense/MS_ModOriginResolver"

local Entries = {}
local Core = Shared.Core
local TagUtils = Shared.TagUtils
local Config = Shared.Config
local Pricing = Shared.Pricing

function Entries.applyRuntimeOverride(fullType, data, runtimeRules)
    local intrinsicScore = tonumber(data.intrinsicScore or data.basePrice)
        or (Config.pricing.minPrice or 1)
    local liveData = {
        item = fullType,
        intrinsicScore = intrinsicScore,
        basePrice = intrinsicScore,
        rawScore = intrinsicScore,
        tags = Shared.copyArray(data.tags or {}),
        stockRange = {
            min = math.max(0, tonumber(data.stockRange and data.stockRange.min) or 0),
            max = math.max(0, tonumber(data.stockRange and data.stockRange.max) or 0),
        },
        vesselPricing = Core.deepCopy(data.vesselPricing),
        isActualLiquid = data.isActualLiquid == true,
        foodState = data.foodState,
        isConservedBundle = data.isConservedBundle == true,
        exactPrice = data.exactPrice,
    }

    if not runtimeRules or type(runtimeRules.getOverride) ~= "function" then
        return liveData
    end

    local override = runtimeRules.getOverride(fullType)
    if type(override) ~= "table" then
        return liveData
    end

    if type(override.tags) == "table" and #override.tags > 0 then
        liveData.tags = TagUtils.unique(override.tags)
    else
        local merged = Shared.copyArray(liveData.tags)
        if type(override.addTags) == "table" and #override.addTags > 0 then
            for _, tag in ipairs(override.addTags) do
                merged[#merged + 1] = tostring(tag)
            end
        end

        if type(override.removeTags) == "table" and #override.removeTags > 0 then
            local removeSet = {}
            for _, tag in ipairs(override.removeTags) do
                local text = tostring(tag or "")
                if text ~= "" then
                    removeSet[text] = true
                end
            end

            local filtered = {}
            for _, tag in ipairs(merged) do
                if not removeSet[tostring(tag or "")] then
                    filtered[#filtered + 1] = tag
                end
            end
            merged = filtered
        end

        liveData.tags = TagUtils.unique(merged)
    end

    if type(override.price) == "number" then
        -- Exact runtime rule is final policy, not intrinsic item value.
        liveData.exactPrice = math.max(Config.pricing.minPrice or 1, Core.round(override.price))
    end

    if type(override.stock) == "table" then
        if override.stock.min ~= nil then
            liveData.stockRange.min = math.max(0, math.floor(tonumber(override.stock.min) or 0))
        end
        if override.stock.max ~= nil then
            liveData.stockRange.max = math.max(0, math.floor(tonumber(override.stock.max) or 0))
        end
        if liveData.stockRange.min > liveData.stockRange.max then
            liveData.stockRange.min = liveData.stockRange.max
        end
    end

    return liveData
end

function Entries.buildLiveEntry(fullType, itemData, sourceOrigin, category, primary, sharedTags, sharedExpandedTags, sharedHierarchy)
    local moduleName, typeName = Core.splitFullType(fullType)
    local intrinsicScore = tonumber(itemData.intrinsicScore or itemData.basePrice)
        or (Config.pricing.minPrice or 1)

    local tags = sharedTags or Shared.copyArray(itemData.tags or {})
    local resolvedPrimary = primary or Shared.getPrimaryTag(tags)
    local resolvedCategory = category or TagUtils.categoryFromPrimary(resolvedPrimary)
    local expandedTags = sharedExpandedTags or TagUtils.expandHierarchy(tags)
    local hierarchy = sharedHierarchy
    if not hierarchy and MarketSense.TagMapper and MarketSense.TagMapper.getDefinition then
        hierarchy = MarketSense.TagMapper.getDefinition(resolvedPrimary)
    end

    local stockRange = itemData.stockRange
    local baseMin = math.max(0, tonumber(stockRange and stockRange.min) or 0)
    local baseMax = math.max(baseMin, tonumber(stockRange and stockRange.max) or 0)
    local stockMult = tonumber(Config and Config.stock and Config.stock.globalMultiplier) or 1.0
    local stockCap = tonumber(Config and Config.stock and Config.stock.maxCap) or 100
    local scaledMax = math.min(stockCap, math.max(0, math.floor((baseMax * stockMult) + 0.5)))
    local scaledMin = math.min(scaledMax, math.max(0, math.floor((baseMin * stockMult) + 0.5)))

    local resolvedOrigin = ModOriginResolver.normalizeModId(sourceOrigin, moduleName)
    local resolvedModName = ModOriginResolver.resolveDisplayName(resolvedOrigin, itemData.sourceModName)
    local entry = {
        fullType = fullType,
        moduleName = moduleName,
        typeName = typeName,
        origin = resolvedOrigin,
        sourceModId = resolvedOrigin,
        sourceModName = resolvedModName,
        category = resolvedCategory,
        primary = resolvedPrimary,
        tags = tags,
        expandedTags = expandedTags,
        subcategory = (type(hierarchy) == "table" and hierarchy.subcategory) or itemData.subcategory or "General",
        leaf = (type(hierarchy) == "table" and hierarchy.leaf) or itemData.leaf or resolvedPrimary,
        primaryPrefix = (type(hierarchy) == "table" and hierarchy.primaryPrefix) or itemData.primaryPrefix,
        intrinsicScore = intrinsicScore,
        basePrice = intrinsicScore,
        price = Config.pricing.minPrice or 1,
        rawScore = intrinsicScore,
        exactPrice = itemData.exactPrice,
        foodState = itemData.foodState,
        confidence = 1,
        baseStock = { min = baseMin, max = baseMax },
        stock = { min = scaledMin, max = scaledMax },
        vesselPricing = itemData.vesselPricing,
        isActualLiquid = itemData.isActualLiquid == true,
        isConservedBundle = itemData.isConservedBundle == true,
        pricingSource = itemData.exactPrice ~= nil and "override" or "intrinsic-cache",
        availability = itemData.availability or Availability.get(fullType),
        source = "pzs1-cache",
    }

    if Pricing and type(Pricing.finalizeCatalogEntryPrice) == "function" then
        local effectivePrice, sourceLabel = Pricing.finalizeCatalogEntryPrice(entry)
        entry.price = effectivePrice or (Config.pricing.minPrice or 1)
        entry.pricingSource = sourceLabel or entry.pricingSource
    elseif Pricing and type(Pricing.finalizeIntrinsicSnapshot) == "function" then
        local finalized = Pricing.finalizeIntrinsicSnapshot(entry, false)
        if type(finalized) == "table" then
            entry.price = tonumber(finalized.price) or entry.price
            entry.subcategory = finalized.subcategory or entry.subcategory
            entry.leaf = finalized.leaf or entry.leaf
            entry.primaryPrefix = finalized.primaryPrefix or entry.primaryPrefix
        end
    end
    if MarketSense.PolicyEngine and type(MarketSense.PolicyEngine.IsEntryBlocked) == "function" then
        entry.policyBlocked = MarketSense.PolicyEngine.IsEntryBlocked(entry) == true
    end
    return entry
end

return Entries
