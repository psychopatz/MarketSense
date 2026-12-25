-- Exports a deterministic live runtime parity snapshot from Project Zomboid to
-- PsychopatzCore LocalStore (`local/marketsense/live_parity_snapshot.json`) so
-- the offline MarketSense Workbench can verify 100% live-vs-harness parity
-- across membership, taxonomy/tags, intrinsicScore, finalPrice, and stock.
-- Zero direct getModStorage() calls; Kahlua2-safe Lua 5.1.

local PC_Util = require "PsychopatzCore/Collections/PC_Util"
local LocalStore = require "PsychopatzCore/Storage/PsychopatzLocalStore"
local Shared = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_Shared"
local ModOriginResolver = require "MarketSense/MS_ModOriginResolver"
local PolicyEngine = require "MarketSense/Policy/MS_PolicyEngine"
local PolicySchema = require "MarketSense/Policy/MS_PolicySchema"

MarketSense = MarketSense or {}
MarketSense.ParityExport = MarketSense.ParityExport or {}

local Export = MarketSense.ParityExport

Export.NAMESPACE = "marketsense"
Export.REL_PATH = "live_parity_snapshot.json"
Export.OUTPUT_HINT = "Zomboid/mod_storage/psychopatzcore/local/marketsense/live_parity_snapshot.json"

local JSON_LIMITS = {
    maxString = 32 * 1024 * 1024,
    maxDepth = 16,
    maxCollection = 250000,
}

local function copyTags(tags)
    local out = {}
    if type(tags) ~= "table" then return out end
    for i = 1, #tags do
        out[i] = tostring(tags[i])
    end
    return out
end

local function currentWorldGenSeed()
    if WorldGenParams and WorldGenParams.INSTANCE then
        local params = WorldGenParams.INSTANCE
        if type(params.getSeedString) == "function" then
            local seedString = params:getSeedString()
            if seedString ~= nil and tostring(seedString) ~= "" then
                return tostring(seedString)
            end
        end
        if type(params.getSeed) == "function" then
            local seed = params:getSeed()
            if seed ~= nil then
                return tostring(seed)
            end
        end
    end
    return ""
end

local function snapshotSandboxVars()
    local raw = SandboxVars and SandboxVars.MarketSense or nil
    if type(raw) ~= "table" then return {} end
    local out = {}
    for k, v in pairs(raw) do
        local tv = type(v)
        if tv == "number" or tv == "boolean" or tv == "string" then
            out[tostring(k)] = v
        end
    end
    return out
end

local function extractTagAxes(tags)
    local axes = {
        craft = nil,
        rarity = nil,
        tier = nil,
        trade = {},
        roles = {},
        themes = {},
        facets = {},
    }
    for i = 1, #(tags or {}) do
        local t = tostring(tags[i] or "")
        if string.sub(t, 1, 6) == "Craft." then
            axes.craft = t
        elseif string.sub(t, 1, 7) == "Rarity." then
            axes.rarity = t
        elseif string.sub(t, 1, 5) == "Tier." then
            axes.tier = t
        elseif string.sub(t, 1, 6) == "Trade." then
            axes.trade[#axes.trade + 1] = t
        elseif string.sub(t, 1, 5) == "Role." then
            axes.roles[#axes.roles + 1] = t
        elseif string.sub(t, 1, 6) == "Theme." then
            axes.themes[#axes.themes + 1] = t
        elseif string.sub(t, 1, 9) == "FireMode."
            or string.sub(t, 1, 5) == "Feed."
            or string.sub(t, 1, 11) == "Protection."
            or string.sub(t, 1, 7) == "Hazard."
        then
            axes.facets[#axes.facets + 1] = t
        end
    end
    return axes
end

function Export.BuildSnapshot()
    local registry = MarketSense.ItemsRegistry
    if registry and type(registry.ensureLoaded) == "function" then
        registry.ensureLoaded(false)
    end
    if registry and type(registry.refreshCatalogPrices) == "function" then
        registry.refreshCatalogPrices()
    end

    local state = registry and registry.state or {}
    local catalog = state.catalog or {}
    local itemsMap = catalog.items or {}
    local activeState = Shared.buildActiveModState()
    local activePolicy = PolicyEngine and type(PolicyEngine.GetActivePolicy) == "function"
        and PolicyEngine.GetActivePolicy() or PolicySchema.NewEmpty()
    local policyFp = PolicyEngine and type(PolicyEngine.GetFingerprint) == "function"
        and PolicyEngine.GetFingerprint() or PolicySchema.Fingerprint(activePolicy)

    local keys = {}
    for fullType in pairs(itemsMap) do
        keys[#keys + 1] = tostring(fullType)
    end
    PC_Util.sort(keys, PC_Util.compareStringAsc)

    local rows = {}
    for i = 1, #keys do
        local ft = keys[i]
        local entry = itemsMap[ft]
        if type(entry) == "table" then
            local baseStock = type(entry.baseStock) == "table" and entry.baseStock or entry.stock or {}
            local finalStock = type(entry.stock) == "table" and entry.stock or baseStock
            local avail = type(entry.availability) == "table" and entry.availability or nil
            local sourceModId = ModOriginResolver.normalizeModId(entry.origin or entry.sourceModId, entry.moduleName)
            local originName = ModOriginResolver.resolveDisplayName(sourceModId, entry.sourceModName)
            local copiedTags = copyTags(entry.tags)
            rows[#rows + 1] = {
                fullType = ft,
                tags = copiedTags,
                tagAxes = extractTagAxes(copiedTags),
                primary = tostring(entry.primary or (entry.tags and entry.tags[1]) or ""),
                category = tostring(entry.category or "Misc"),
                subcategory = tostring(entry.subcategory or "General"),
                leaf = tostring(entry.leaf or ""),
                primaryPrefix = tostring(entry.primaryPrefix or ""),
                origin = sourceModId,
                sourceModId = sourceModId,
                originName = originName,
                intrinsicScore = tonumber(entry.intrinsicScore or entry.basePrice or entry.rawScore) or 0,
                finalPrice = math.floor((tonumber(entry.price) or 0) + 0.5),
                pricingSource = tostring(entry.pricingSource or "intrinsic-cache"),
                usageStats = type(entry.usageStats) == "table" and entry.usageStats or nil,
                mathBreakdown = type(entry.mathBreakdown) == "table" and entry.mathBreakdown or nil,
                baseStock = {
                    min = math.max(0, math.floor(tonumber(baseStock.min) or 0)),
                    max = math.max(0, math.floor(tonumber(baseStock.max) or 0)),
                },
                finalStock = {
                    min = math.max(0, math.floor(tonumber(finalStock.min) or 0)),
                    max = math.max(0, math.floor(tonumber(finalStock.max) or 0)),
                },
                availabilityStatus = tostring((avail and avail.status) or "obtainable"),
                policyBlocked = entry.policyBlocked == true,
                isActualLiquid = entry.isActualLiquid == true,
                foodState = entry.foodState ~= nil and tostring(entry.foodState) or nil,
            }
        end
    end

    local stale = state.stale == true
    local lastCat = type(state.lastCatalog) == "table" and state.lastCatalog or {}
    return {
        schema = "MarketSense.LiveParitySnapshot",
        schemaVersion = 2,
        exportedAt = Shared.getTimestamp(),
        gameVersion = activeState.gameVersion
            or (Shared.getGameVersionString and Shared.getGameVersionString())
            or "unknown",
        activeMods = activeState.activeMods or {},
        activeModsHash = activeState.activeModsHash or "",
        mods = type(catalog.mods) == "table" and catalog.mods or ModOriginResolver.buildModSummaryTable(itemsMap),
        signatureVersion = tostring(lastCat.signatureVersion or registry.SIGNATURE_VERSION or ""),
        expectedSignatureVersion = tostring(registry.SIGNATURE_VERSION or ""),
        pricingHeuristicVersion = tonumber(lastCat.pricingHeuristicVersion) or tonumber(registry.PRICING_HEURISTIC_VERSION) or 0,
        expectedPricingHeuristicVersion = tonumber(registry.PRICING_HEURISTIC_VERSION) or 0,
        catalogStale = stale,
        worldGenSeed = currentWorldGenSeed(),
        sandboxVars = snapshotSandboxVars(),
        policyFingerprint = tostring(policyFp or ""),
        policy = PolicySchema.Sanitize(activePolicy),
        itemCount = #rows,
        items = rows,
    }
end

function Export.WriteSnapshot()
    local snapshot = Export.BuildSnapshot()
    local ok, err = LocalStore.saveJson(Export.NAMESPACE, Export.REL_PATH, snapshot, JSON_LIMITS)
    if not ok then
        return false, err or "parity_snapshot_write_failed", snapshot
    end
    Shared.log("Info", "Exported MarketSense live parity snapshot ("
        .. tostring(snapshot.itemCount or 0) .. " items, policyFp="
        .. tostring(snapshot.policyFingerprint or "") .. ") to " .. Export.OUTPUT_HINT)
    return true, Export.OUTPUT_HINT, snapshot
end

return Export
