require "MarketSense/MS_Config"
require "MarketSense/MS_Core"
require "MarketSense/MS_PropertyReader"
require "MarketSense/MS_AutoTag"
require "MarketSense/MS_Pricing"
require "MarketSense/MS_Stock"
require "MarketSense/MS_TagUtils"
require "MarketSense/MS_ItemAvailability"
require "MarketSense/signatures/tags/MS_TagMapper"

local Shared = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_Shared"
require "MarketSense/ItemsRegistry/MS_ItemsRegistry_IO"
require "MarketSense/ItemsRegistry/MS_ItemsRegistry_Build"
local Runtime = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_Runtime"

local Registry = Shared.Registry
MarketSense = MarketSense or {}
MarketSense.ItemsRegistry = Registry
local Availability = MarketSense.ItemAvailability

Registry.loadCatalogFromCache = Runtime.loadCatalogFromCache
Registry.rebuildCache = Runtime.rebuildCache
Registry.ensureLoaded = Runtime.ensureLoaded
Registry.regenerate = Runtime.rebuildCache
Registry.refreshCatalogPrices = Runtime.refreshCatalogPrices
Registry.scheduleRebuild = Runtime.scheduleRebuild
Registry.cancelPendingRebuild = Runtime.cancelPendingRebuild
Registry.getBuildProgress = Runtime.getBuildProgress

local Query = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_Query"
Registry.queryItems = Query.query
Registry.sampleItems = Query.sample
Registry.getQueryItem = Query.get
Registry.isQueryReady = Query.isReady
Registry.getQueryRevision = Query.getRevision
Registry.invalidateQuery = Query.invalidate

function Registry.getAvailability(fullType)
    if not Availability or type(Availability.get) ~= "function" then
        return nil
    end
    return Availability.get(fullType)
end

function Registry.isMarketEligible(fullType)
    return Availability and Availability.isEligible
        and Availability.isEligible(fullType) == true or false
end

function Registry.getAvailabilitySummary()
    if Availability and Availability.getSummary then
        return Availability.getSummary()
    end
    return {}
end

function Registry.getRaw(fullType)
    if type(fullType) ~= "string" or fullType == "" then
        return nil
    end

    if type(Registry.refreshCatalogPrices) == "function" then
        Registry.refreshCatalogPrices()
    end

    local catalog = Registry.state and Registry.state.catalog
    if type(catalog) == "table" and type(catalog.items) == "table" then
        local entry = catalog.items[fullType]
        if type(entry) == "table" then return entry end
    end

    local masterList = MarketSense.Config and MarketSense.Config.MasterList
    if type(masterList) == "table" and type(masterList[fullType]) == "table" then
        return masterList[fullType]
    end

    return nil
end

function Registry.get(fullType)
    local entry = Registry.getRaw(fullType)
    if type(entry) ~= "table" then return nil end
    return MarketSense.Core.deepCopy(entry)
end

function Registry.getAllKnown()
    if type(Registry.refreshCatalogPrices) == "function" then
        Registry.refreshCatalogPrices()
    end
    local catalog = Registry.state and Registry.state.catalog
    if type(catalog) == "table" and type(catalog.items) == "table" then
        -- The catalog is immutable between registry commits. Build one
        -- caller-owned row snapshot instead of deep-copying thousands of rows
        -- on every debug-window refresh/search cycle.
        if type(Registry.state.knownSnapshot) ~= "table" then
            Registry.state.knownSnapshot = MarketSense.Core.deepCopy(catalog.items)
        end
        return MarketSense.Core.shallowCopy(Registry.state.knownSnapshot)
    end

    local masterList = MarketSense.Config and MarketSense.Config.MasterList
    if type(masterList) == "table" then
        if type(Registry.state.knownSnapshot) ~= "table" then
            Registry.state.knownSnapshot = MarketSense.Core.deepCopy(masterList)
        end
        return MarketSense.Core.shallowCopy(Registry.state.knownSnapshot)
    end

    return {}
end

return Registry
