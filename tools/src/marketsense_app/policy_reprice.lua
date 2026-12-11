-- Fast Lua 5.1 bridge executing the real MarketSense Policy engine, Schema codec,
-- catalog repricer (~100 ms for 4,414 items), and InventoryItem instance simulator.
-- Keeps 100% logic parity with the in-game mod — zero re-implementation in Python.

local modRoot = assert(arg[1], "MarketSense mod root is required")
local inputPath = assert(arg[2], "Input JSON path is required")
local outputPath = assert(arg[3], "Output JSON path is required")

local coreSharedRoot = modRoot .. "/../../../../psychopatzCore/Contents/mods/PsychopatzCore/common/media/lua/shared/?.lua"
package.path = modRoot .. "/common/media/lua/shared/?.lua;" .. coreSharedRoot .. ";" .. package.path
_G.unpack = _G.unpack or table.unpack

local Json = require "PsychopatzCore/Serialization/PsychopatzJson"
local Backend = require "PsychopatzCore/Storage/PsychopatzStorageBackend"
local MemoryBackend = require "PsychopatzCore/Storage/PsychopatzStorageMemoryBackend"
local StoreManager = require "PsychopatzCore/Storage/PsychopatzStoreManager"

local mem = MemoryBackend.new()
Backend.setOverride(mem)
StoreManager.reset()

_G.getActivatedMods = function() return {} end
_G.getCore = function() return { getGameVersionString = function() return "42.23" end } end
_G.getGameTime = function()
    return {
        getYear = function() return 1993 end,
        getMonth = function() return 6 end,
        getDay = function() return 15 end,
        getTimeOfDay = function() return 12 end,
        getMinutes = function() return 0 end,
    }
end

local JSON_LIMITS = {
    maxString = 64 * 1024 * 1024,
    maxDepth = 24,
    maxCollection = 250000,
}

local function readJsonFile(path)
    local f = assert(io.open(path, "rb"))
    local raw = f:read("*a")
    f:close()
    local decoded, err = Json.Decode(raw, JSON_LIMITS)
    if type(decoded) ~= "table" then
        error("Failed to decode input JSON: " .. tostring(err))
    end
    return decoded
end

local function writeJsonFile(path, payload)
    local encoded, err = Json.Encode(payload, JSON_LIMITS)
    if not encoded then
        error("Failed to encode output JSON: " .. tostring(err))
    end
    local f = assert(io.open(path, "wb"))
    f:write(encoded)
    f:close()
end

local request = readJsonFile(inputPath)
if type(request.sandbox) == "table" then
    _G.SandboxVars = { MarketSense = request.sandbox }
else
    _G.SandboxVars = { MarketSense = {} }
end

local api = require "MarketSense/MS_PublicAPI"
local PolicySchema = require "MarketSense/Policy/MS_PolicySchema"
local PolicyEngine = require "MarketSense/Policy/MS_PolicyEngine"
local TagUtils = MarketSense.TagUtils
local TagMapper = MarketSense.TagMapper
local Pricing = MarketSense.Pricing
local Core = MarketSense.Core
local Registry = MarketSense.ItemsRegistry

local function buildCatalogEntry(row)
    local ft = tostring(row.fullType or "")
    local modName, typeName = Core.splitFullType(ft)
    local tags = type(row.tags) == "table" and row.tags or {}
    local expanded = type(row.expandedTags) == "table" and #row.expandedTags > 0
        and row.expandedTags or TagUtils.expandHierarchy(tags)
    local primary = tostring(row.primary or tags[1] or "Misc")
    local def = TagMapper and TagMapper.getDefinition and TagMapper.getDefinition(primary) or nil
    local category = tostring(row.category or (def and def.root) or TagUtils.categoryFromPrimary(primary) or "Misc")
    local sub = tostring(row.subcategory or (def and def.subcategory) or "General")
    local leaf = tostring(row.leaf or (def and def.leaf) or primary)
    local score = tonumber(row.intrinsicScore) or tonumber(row.rawScore) or tonumber(row.basePrice) or 1
    local rawStock = type(row.baseStock) == "table" and row.baseStock
        or (type(row.stock) == "table" and row.stock)
        or { min = 0, max = 0 }
    local bMin = math.max(0, math.floor(tonumber(rawStock.min) or 0))
    local bMax = math.max(bMin, math.floor(tonumber(rawStock.max) or 0))
    return {
        fullType = ft,
        moduleName = row.moduleName or modName,
        typeName = row.typeName or typeName,
        sourceModId = tostring(row.sourceModId or row.origin or modName),
        sourceModName = tostring(row.sourceModName or row.origin or modName),
        category = category,
        subcategory = sub,
        leaf = leaf,
        primary = primary,
        primaryPrefix = row.primaryPrefix or (def and def.primaryPrefix) or nil,
        tags = tags,
        expandedTags = expanded,
        intrinsicScore = score,
        basePrice = score,
        rawScore = score,
        price = 1,
        baseStock = { min = bMin, max = bMax },
        stock = { min = bMin, max = bMax },
        vesselPricing = type(row.vesselPricing) == "table" and row.vesselPricing or nil,
        isActualLiquid = row.isActualLiquid == true,
        foodState = row.foodState,
        availability = { status = "obtainable", obtainable = true },
    }
end

local function seedCatalog(itemsList)
    local map = {}
    local count = 0
    for i = 1, #(itemsList or {}) do
        local entry = buildCatalogEntry(itemsList[i])
        if entry.fullType ~= "" then
            map[entry.fullType] = entry
            count = count + 1
        end
    end
    Registry.state.loaded = true
    Registry.state.stale = false
    Registry.state.catalog = { items = map, total = count }
    MarketSense.Config.MasterList = map
    MarketSense.Config.ItemRegistryRevision = (tonumber(MarketSense.Config.ItemRegistryRevision) or 0) + 1
    return map
end

local mode = tostring(request.mode or "reprice")
local response = { ok = true, mode = mode }

if mode == "codec" then
    local action = tostring(request.action or "sanitize")
    if action == "encode" then
        local clean, warnings = PolicySchema.Sanitize(request.policy or {})
        local code, err = PolicySchema.EncodeShareCode(clean)
        response.ok = code ~= nil
        response.error = err
        response.policy = clean
        response.shareCode = code
        response.fingerprint = PolicySchema.Fingerprint(clean)
        response.warnings = warnings or {}
    elseif action == "decode" then
        local decoded, err, warnings = PolicySchema.DecodeShareCode(tostring(request.shareCode or ""))
        response.ok = decoded ~= nil
        response.error = err
        response.policy = decoded
        response.fingerprint = decoded and PolicySchema.Fingerprint(decoded) or nil
        response.warnings = warnings or {}
    elseif action == "diff" then
        local clean, warnings = PolicySchema.Sanitize(request.policy or {})
        local catalogSet = nil
        if type(request.catalogKeys) == "table" and #request.catalogKeys > 0 then
            catalogSet = {}
            for i = 1, #request.catalogKeys do catalogSet[request.catalogKeys[i]] = true end
        end
        local modSet = nil
        if type(request.activeMods) == "table" and #request.activeMods > 0 then
            modSet = { Vanilla = true, Base = true }
            for i = 1, #request.activeMods do modSet[request.activeMods[i]] = true end
        end
        local diffRows, diffCounts = PolicySchema.DiffSummary(clean, catalogSet, modSet)
        response.policy = clean
        response.fingerprint = PolicySchema.Fingerprint(clean)
        response.diffRows = diffRows
        response.diffCounts = diffCounts
        response.warnings = warnings or {}
    else
        local clean, warnings = PolicySchema.Sanitize(request.policy or {})
        response.policy = clean
        response.fingerprint = PolicySchema.Fingerprint(clean)
        response.isEmpty = PolicySchema.IsEmpty(clean)
        response.warnings = warnings or {}
    end
elseif mode == "reprice" then
    local itemsMap = seedCatalog(request.items or {})

    -- 1. Compute baseline (Standard empty policy, current sandbox) if requested
    local baselineByType = {}
    if request.includeBaseline ~= false then
        local prevSandbox = _G.SandboxVars
        _G.SandboxVars = { MarketSense = { EconomyPreset = 1 } }
        PolicyEngine.ApplyPolicy(PolicySchema.NewEmpty())
        for ft, entry in pairs(itemsMap) do
            baselineByType[ft] = {
                price = tonumber(entry.price) or 0,
                stock = { min = entry.stock.min, max = entry.stock.max },
                blocked = entry.policyBlocked == true,
            }
        end
        _G.SandboxVars = prevSandbox
    end

    -- 2. Apply target policy
    local okApply, cleanPolicy, warnings = PolicyEngine.ApplyPolicy(request.policy or {})
    local results = {}
    for ft, entry in pairs(itemsMap) do
        local price = tonumber(entry.price) or 0
        local base = baselineByType[ft]
        local basePrice = base and base.price or price
        local delta = price - basePrice
        local deltaPct = basePrice > 0 and math.floor(((delta / basePrice) * 1000) + 0.5) / 10 or 0
        results[ft] = {
            price = price,
            pricingSource = entry.pricingSource or "intrinsic-cache",
            stock = { min = entry.stock.min, max = entry.stock.max },
            blocked = entry.policyBlocked == true,
            baselinePrice = basePrice,
            baselineStock = base and base.stock or { min = entry.stock.min, max = entry.stock.max },
            baselineBlocked = base and base.blocked == true or false,
            deltaPrice = delta,
            deltaPercent = deltaPct,
        }
    end

    local modSet = nil
    if type(request.activeMods) == "table" and #request.activeMods > 0 then
        modSet = { Vanilla = true, Base = true }
        for i = 1, #request.activeMods do modSet[request.activeMods[i]] = true end
    end
    local diffRows, diffCounts = PolicySchema.DiffSummary(cleanPolicy, itemsMap, modSet)
    local shareCode = PolicySchema.EncodeShareCode(cleanPolicy)

    response.ok = okApply == true
    response.policy = cleanPolicy
    response.fingerprint = PolicyEngine.GetFingerprint()
    response.shareCode = shareCode
    response.warnings = warnings or {}
    response.diffRows = diffRows
    response.diffCounts = diffCounts
    response.results = results
elseif mode == "instance" then
    local row = request.item or {}
    local itemsMap = seedCatalog({ row })
    PolicyEngine.ApplyPolicy(request.policy or {})

    local ft = tostring(row.fullType or "")
    local entry = itemsMap[ft]
    local condRatio = math.max(0, math.min(1, tonumber(request.conditionRatio) or 1.0))
    local usesRatio = math.max(0, math.min(1, tonumber(request.usesRatio) or 1.0))
    local foodState = tostring(request.foodState or "fresh")

    local mockItem = {
        getConditionMax = function() return 100 end,
        getCondition = function() return math.floor(condRatio * 100 + 0.5) end,
        getCurrentUsesFloat = function() return usesRatio end,
        getUsedDelta = function() return usesRatio end,
        isRotten = function() return foodState == "rotten" end,
        isFresh = function() return foodState == "fresh" end,
        getFluidContainer = function() return nil end,
    }

    local catalogPrice = entry and tonumber(entry.price) or 0
    -- For opened food preview, mirror MS_FoodPricing.applyPolicy scaling when foodState == "opened"
    local instancePrice = api.GetPriceForInstance(ft, mockItem)
    if foodState == "opened" and entry and entry.category == "Food" then
        local cfg = MarketSense.ItemRuntimeConfig
        local rawPenalty = tonumber(cfg and cfg.foodPricing and cfg.foodPricing.openedPenalty) or 0.72
        local impact = tonumber(cfg and cfg.pricing and cfg.pricing.conditionImpactMultiplier) or 1.0
        local mult = math.max(0.05, math.min(2.0, 1.0 - ((1.0 - rawPenalty) * impact)))
        instancePrice = math.max(1, math.floor((instancePrice * mult) + 0.5))
    end

    response.fullType = ft
    response.catalogPrice = catalogPrice
    response.instancePrice = instancePrice
    response.blocked = entry and entry.policyBlocked == true or false
    response.conditionImpactPercent = MarketSense.ItemRuntimeConfig
        and MarketSense.ItemRuntimeConfig.pricing
        and MarketSense.ItemRuntimeConfig.pricing.usedConditionImpactPercent or 100
else
    response.ok = false
    response.error = "unknown_mode:" .. mode
end

writeJsonFile(outputPath, response)
