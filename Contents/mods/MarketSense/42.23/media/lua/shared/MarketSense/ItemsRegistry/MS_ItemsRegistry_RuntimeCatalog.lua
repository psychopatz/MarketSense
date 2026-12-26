-- MarketSense ItemsRegistry catalog population, live price refresh, and cache load.
local Shared = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_Shared"
local ModOriginResolver = require "MarketSense/MS_ModOriginResolver"
local IO = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_IO"
local Build = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_Build"
local Availability = require "MarketSense/MS_ItemAvailability"

local Catalog = {}
local Registry = Shared.Registry
local TagUtils = Shared.TagUtils
local Config = Shared.Config

function Catalog.currentPricingRevision()
    local cfg = MarketSense and MarketSense.ItemRuntimeConfig or Config
    return tonumber(cfg and cfg.pricingRevision) or 0
end

local function cachedAvailability(fullType, stale)
    return {
        fullType = fullType,
        status = stale and "stale_cache" or "cached",
        obtainable = true,
        confidence = 0,
        channels = {},
        references = {},
        exclusions = {},
        engineSignals = {},
        reason = stale and "using the previous runtime cache while live data is loading"
            or "using persisted PZS1 runtime catalog",
        source = "PsychopatzCore ModStorage PZS1",
    }
end

function Catalog.populateCatalog(catalogData, activeState, options)
    options = options or {}
    local cacheOnly = options.cacheOnly == true
    local stale = options.stale == true
    local runtimeRules = Shared.ensureRuntimeRules()
    if runtimeRules and runtimeRules.loadFromFile then
        runtimeRules.loadFromFile(false)
    end
    local hasRulesOverride = runtimeRules ~= nil and type(runtimeRules.getOverride) == "function"
    local hasRulesSkip = runtimeRules ~= nil and type(runtimeRules.shouldSkip) == "function"
    local tagMapper = MarketSense.TagMapper
    local pricingRev = Catalog.currentPricingRevision()

    local catalog = {
        items = {},
        total = 0,
        modules = {},
        categories = {},
        tags = {},
        files = { { path = "local/marketsense/catalog.bin" } },
        groupCount = #(catalogData and catalogData.groups or {}),
        activeModsHash = activeState.activeModsHash,
        intrinsicConfigHash = catalogData and catalogData.intrinsicConfigHash or Shared.buildIntrinsicConfigHash(),
        generatedAt = catalogData and catalogData.generatedAt or nil,
        source = cacheOnly and (stale and "stale-pzs1-cache" or "pzs1-cache") or "live-cache",
        stale = stale,
    }

    local minPrice = (Config and Config.pricing and Config.pricing.minPrice) or 1
    local catalogItems = catalog.items
    local catalogModules = catalog.modules
    local catalogCategories = catalog.categories
    local catalogTags = catalog.tags

    for _, group in ipairs(catalogData and catalogData.groups or {}) do
        if Shared.isOriginActive(group.origin, activeState.activeModSet) then
            local baseTags = TagUtils.unique(group.tags or {})
            local groupPrimary = Shared.getPrimaryTag(baseTags)
            local groupCategory = group.category or TagUtils.categoryFromPrimary(groupPrimary)
            local groupExpandedTags = TagUtils.expandHierarchy(baseTags)
            local groupHierarchy = (tagMapper and tagMapper.getDefinition and tagMapper.getDefinition(groupPrimary)) or {
                subcategory = group.subcategory or "General",
                leaf = group.leaf or groupPrimary,
                primaryPrefix = group.primaryPrefix,
            }

            for _, row in ipairs(group.items or {}) do
                local fullType = tostring(row[1] or "")
                if fullType ~= "" then
                    local skip = hasRulesSkip and runtimeRules.shouldSkip(fullType) or false
                    local availability = cacheOnly
                        and cachedAvailability(fullType, stale)
                        or Availability.get(fullType)
                    if availability.status ~= "obtainable" then
                        skip = skip or not cacheOnly
                    end
                    if not skip then
                        local score = tonumber(row[2]) or minPrice
                        local itemOverride = hasRulesOverride and runtimeRules.getOverride(fullType) or nil
                        local liveEntry
                        if itemOverride == nil then
                            local baseData = {
                                item = fullType,
                                intrinsicScore = score,
                                basePrice = score,
                                rawScore = score,
                                tags = baseTags,
                                stockRange = {
                                    min = math.max(0, tonumber(row[3]) or 0),
                                    max = math.max(0, tonumber(row[4]) or 0),
                                },
                                vesselPricing = row[5],
                                isActualLiquid = row[6] == true,
                                foodState = row[7],
                                isConservedBundle = row[8] == true,
                                availability = availability,
                                subcategory = group.subcategory,
                                leaf = group.leaf,
                                primaryPrefix = group.primaryPrefix,
                            }
                            liveEntry = Build.buildLiveEntry(
                                fullType, baseData, group.origin,
                                groupCategory, groupPrimary,
                                baseTags, groupExpandedTags, groupHierarchy
                            )
                        else
                            local baseData = {
                                item = fullType,
                                intrinsicScore = score,
                                basePrice = score,
                                rawScore = score,
                                tags = Shared.copyArray(baseTags),
                                stockRange = {
                                    min = math.max(0, tonumber(row[3]) or 0),
                                    max = math.max(0, tonumber(row[4]) or 0),
                                },
                                vesselPricing = Shared.Core.deepCopy(row[5]),
                                isActualLiquid = row[6] == true,
                                foodState = row[7],
                                isConservedBundle = row[8] == true,
                            }
                            local liveData = Build.applyRuntimeOverride(fullType, baseData, runtimeRules)
                            liveData.availability = availability
                            liveEntry = Build.buildLiveEntry(fullType, liveData, group.origin, nil, nil)
                        end
                        catalogItems[fullType] = liveEntry
                        catalog.total = catalog.total + 1
                        catalogModules[liveEntry.moduleName] = (catalogModules[liveEntry.moduleName] or 0) + 1
                        catalogCategories[liveEntry.category] = (catalogCategories[liveEntry.category] or 0) + 1
                        local entryTags = liveEntry.tags
                        for tIdx = 1, #entryTags do
                            local tag = entryTags[tIdx]
                            catalogTags[tag] = (catalogTags[tag] or 0) + 1
                        end
                    end
                end
            end
        end
    end

    catalog.mods = ModOriginResolver.buildModSummaryTable(catalogItems)

    -- Share one authoritative catalog table (zero duplicate MasterList deepCopy).
    MarketSense.Config = MarketSense.Config or {}
    MarketSense.Config.MasterList = catalogItems
    MarketSense.Config.ItemRegistryRevision = (tonumber(MarketSense.Config.ItemRegistryRevision) or 0) + 1

    Registry.state.loaded = true
    Registry.state.activeModsHash = activeState.activeModsHash
    Registry.state.intrinsicConfigHash = catalog.intrinsicConfigHash
    Registry.state.appliedPricingRevision = pricingRev
    Registry.state.catalog = catalog
    Registry.state.lastCatalog = catalogData
    Registry.state.stale = stale
    Registry.state.knownSnapshot = nil

    return catalog
end

-- O(1) revision check; only runs zero-copy O(n) arithmetic when pricingRevision changes.
function Catalog.refreshCatalogPrices()
    local catalog = Registry.state.catalog
    if type(catalog) ~= "table" or type(catalog.items) ~= "table" then
        return false
    end

    local currentRev = Catalog.currentPricingRevision()
    if Registry.state.appliedPricingRevision == currentRev then
        return false
    end

    local finalizeFast = Shared.Pricing and Shared.Pricing.finalizeCatalogEntryPrice
    local finalizeFull = Shared.Pricing and Shared.Pricing.finalizeIntrinsicSnapshot
    local cfg = MarketSense and MarketSense.ItemRuntimeConfig or Config
    local globalStockMult = tonumber(cfg and cfg.stock and cfg.stock.globalMultiplier) or 1.0
    local stockCap = tonumber(cfg and cfg.stock and cfg.stock.maxCap) or 100
    local policyEngine = MarketSense and MarketSense.PolicyEngine or nil
    local compiled = policyEngine and type(policyEngine.GetCompiled) == "function"
        and policyEngine.GetCompiled() or nil
    local pCats = compiled and compiled.categories or nil
    local pSubs = compiled and compiled.subcategories or nil
    local pMods = compiled and compiled.mods or nil
    local pItems = compiled and compiled.items or nil
    local eligibilityChanged = false

    for fullType, entry in pairs(catalog.items) do
        if type(finalizeFast) == "function" then
            local price, sourceLabel = finalizeFast(entry)
            if price ~= nil then
                entry.price = price
                entry.pricingSource = sourceLabel or "intrinsic-cache"
            end
        elseif type(finalizeFull) == "function" then
            local details = finalizeFull(entry, false)
            if type(details) == "table" then
                entry.price = tonumber(details.price) or entry.price or 0
                entry.pricingSource = details.source or "intrinsic-cache"
            end
        end

        local baseStock = entry.baseStock
        if type(baseStock) == "table" and type(entry.stock) == "table" then
            local itemRule = pItems and pItems[fullType] or nil
            if itemRule and type(itemRule.stock) == "table" then
                local sMax = itemRule.stock.max ~= nil and itemRule.stock.max or baseStock.max
                local sMin = itemRule.stock.min ~= nil and itemRule.stock.min or baseStock.min
                if sMin > sMax then sMin = sMax end
                entry.stock.min = math.max(0, sMin)
                entry.stock.max = math.max(0, sMax)
            else
                local stockMult = globalStockMult
                local catRule = pCats and pCats[entry.category] or nil
                if catRule and catRule.stockMult then stockMult = stockMult * catRule.stockMult end
                local subRule = pSubs and pSubs[tostring(entry.category or "Misc") .. "." .. tostring(entry.subcategory or "General")] or nil
                if subRule and subRule.stockMult then stockMult = stockMult * subRule.stockMult end
                local modRule = pMods and (pMods[entry.sourceModId] or pMods[entry.moduleName]) or nil
                if modRule and modRule.stockMult then stockMult = stockMult * modRule.stockMult end
                local scaledMax = math.min(stockCap, math.max(0, math.floor((baseStock.max * stockMult) + 0.5)))
                local scaledMin = math.min(scaledMax, math.max(0, math.floor((baseStock.min * stockMult) + 0.5)))
                entry.stock.min = scaledMin
                entry.stock.max = scaledMax
            end
        end

        local wasBlocked = entry.policyBlocked == true
        local nowBlocked = policyEngine and type(policyEngine.IsEntryBlocked) == "function"
            and policyEngine.IsEntryBlocked(entry) == true or false
        if nowBlocked ~= wasBlocked then
            entry.policyBlocked = nowBlocked
            eligibilityChanged = true
        end
    end

    if eligibilityChanged then
        MarketSense.Config = MarketSense.Config or {}
        MarketSense.Config.ItemRegistryRevision = (tonumber(MarketSense.Config.ItemRegistryRevision) or 0) + 1
        Registry.state.queryIndex = nil
    end

    Registry.state.appliedPricingRevision = currentRev
    Registry.state.knownSnapshot = nil
    return true
end

function Catalog.loadCatalogFromCache()
    local activeState = Shared.buildActiveModState()
    local catalogData = IO.loadCatalog()
    local valid, reason = IO.validateCatalog(catalogData, activeState)
    if not valid then
        Shared.debugLog("Catalog shard load skipped (" .. tostring(reason) .. ")")
        return nil
    end
    Shared.debugLog("Loading MarketSense PZS1 catalog from " .. Registry.OUTPUT_HINT
        .. " using hash " .. tostring(activeState.activeModsHash))
    return Catalog.populateCatalog(catalogData, activeState, { cacheOnly = true })
end

return Catalog
