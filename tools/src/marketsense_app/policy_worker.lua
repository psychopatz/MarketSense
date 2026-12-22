-- Persistent Lua 5.1 Policy Worker Daemon for the MarketSense desktop harness.
-- Boots MarketSense + PsychopatzCore ONCE, holds the active catalog & Standard
-- baseline in Lua RAM, and serves newline-delimited JSON commands over stdio:
--   load_items  -> seeds catalog + precomputes Standard baseline once
--   reprice     -> applies Policy over warm catalog (~100 ms for 4,414 items)
--   instance    -> simulates Condition/Uses/FoodState (< 1 ms, 60 FPS sliders)
--   codec       -> sanitize / encode MS1 / decode MS1 / diff (< 1 ms)
--   ping / quit -> health & graceful exit

local modRoot = assert(arg[1], "MarketSense mod root is required")
local coreRuntimeSharedRoot = modRoot .. "/../../../../psychopatzCore/Contents/mods/PsychopatzCore/42.23/media/lua/shared/?.lua"
local coreCommonSharedRoot = modRoot .. "/../../../../psychopatzCore/Contents/mods/PsychopatzCore/common/media/lua/shared/?.lua"
package.path = modRoot .. "/42.23/media/lua/shared/?.lua;"
    .. modRoot .. "/common/media/lua/shared/?.lua;"
    .. coreRuntimeSharedRoot .. ";"
    .. coreCommonSharedRoot .. ";"
    .. package.path
_G.unpack = _G.unpack or table.unpack

local rawStdout = io.stdout
local rawStderr = io.stderr

-- Redirect global print() to stderr so MarketSense logs never corrupt stdio JSON frames.
_G.print = function(...)
    local n = select("#", ...)
    local parts = {}
    for i = 1, n do parts[i] = tostring(select(i, ...)) end
    rawStderr:write(table.concat(parts, "\t") .. "\n")
end

local Json = require "PsychopatzCore/Serialization/PsychopatzJson"
local Backend = require "PsychopatzCore/Storage/PsychopatzStorageBackend"
local MemoryBackend = require "PsychopatzCore/Storage/PsychopatzStorageMemoryBackend"
local BinaryCodec = require "PsychopatzCore/Storage/PsychopatzBinaryCodec"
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
_G.SandboxVars = { MarketSense = {} }

local api = require "MarketSense/MS_PublicAPI"
local PolicySchema = require "MarketSense/Policy/MS_PolicySchema"
local PolicyEngine = require "MarketSense/Policy/MS_PolicyEngine"
local TagUtils = MarketSense.TagUtils
local TagMapper = MarketSense.TagMapper
local Core = MarketSense.Core
local Registry = MarketSense.ItemsRegistry

local JSON_LIMITS = {
    maxString = 64 * 1024 * 1024,
    maxDepth = 24,
    maxCollection = 250000,
}

local seededItemsMap = {}
local seededCount = 0
local seededKey = nil
local baselineByType = {}
local lastAppliedKey = nil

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
        conditionMax = math.max(0, tonumber(row.conditionMax) or 0),
        useDelta = math.max(0, tonumber(row.useDelta) or 0),
        fluidCapacity = math.max(0, tonumber(row.fluidCapacity) or 0),
        fluidAmount = math.max(0, tonumber(row.fluidAmount) or 0),
        fluidFilledRatio = math.max(0, math.min(1, tonumber(row.fluidFilledRatio) or 1.0)),
        fluidType = tostring(row.fluidType or ""),
        availability = { status = "obtainable", obtainable = true },
    }
end

local function seedCatalog(itemsList, key)
    local map = {}
    local count = 0
    for i = 1, #(itemsList or {}) do
        local entry = buildCatalogEntry(itemsList[i])
        if entry.fullType ~= "" then
            map[entry.fullType] = entry
            count = count + 1
        end
    end
    seededItemsMap = map
    seededCount = count
    seededKey = key
    Registry.state.loaded = true
    Registry.state.stale = false
    Registry.state.catalog = { items = map, total = count }
    MarketSense.Config.MasterList = map
    MarketSense.Config.ItemRegistryRevision = (tonumber(MarketSense.Config.ItemRegistryRevision) or 0) + 1

    -- Precompute Standard baseline once for this catalog snapshot.
    baselineByType = {}
    _G.SandboxVars = { MarketSense = { EconomyPreset = 1 } }
    PolicyEngine.ApplyPolicy(PolicySchema.NewEmpty())
    for ft, entry in pairs(map) do
        baselineByType[ft] = {
            price = tonumber(entry.price) or 0,
            stock = { min = entry.stock.min, max = entry.stock.max },
            blocked = entry.policyBlocked == true,
        }
    end
    lastAppliedKey = nil
    return count
end

local function applyWorldGenSeed(seed)
    if type(seed) == "string" and seed ~= "" then
        _G.WorldGenParams = {
            INSTANCE = {
                getSeedString = function() return seed end,
            },
        }
    else
        _G.WorldGenParams = nil
    end
end

local function policyApplyKey(policy, sandbox, worldGenSeed)
    local clean = PolicySchema.Sanitize(policy or {})
    local fp = PolicySchema.Fingerprint(clean)
    local sbPreset = type(sandbox) == "table" and tostring(sandbox.EconomyPreset or "") or ""
    return fp .. "|" .. sbPreset .. "|" .. tostring(worldGenSeed or "") .. "|" .. tostring(seededKey or "")
end

local function handleRequest(request)
    local mode = tostring(request.mode or "reprice")
    local response = { ok = true, mode = mode }

    if mode == "ping" then
        response.pong = true
        response.seededCount = seededCount
        response.seededKey = seededKey
        return response
    end

    if mode == "load_items" then
        local count = seedCatalog(request.items or {}, request.catalogKey)
        response.count = count
        response.catalogKey = seededKey
        return response
    end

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
            local catalogSet = seededCount > 0 and seededItemsMap or nil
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
        return response
    end

    if mode == "reprice" then
        if type(request.items) == "table" and #request.items > 0 then
            seedCatalog(request.items, request.catalogKey)
        end
        local worldSeed = type(request.worldGenSeed) == "string" and request.worldGenSeed or ""
        applyWorldGenSeed(worldSeed)
        _G.SandboxVars = { MarketSense = type(request.sandbox) == "table" and request.sandbox or {} }
        local okApply, cleanPolicy, warnings = PolicyEngine.ApplyPolicy(request.policy or {})
        lastAppliedKey = policyApplyKey(cleanPolicy, _G.SandboxVars.MarketSense, worldSeed)

        local includeBaseline = request.includeBaseline ~= false
        local results = {}
        for ft, entry in pairs(seededItemsMap) do
            local price = tonumber(entry.price) or 0
            local base = includeBaseline and baselineByType[ft] or nil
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
        local diffRows, diffCounts = PolicySchema.DiffSummary(cleanPolicy, seededItemsMap, modSet)
        local shareCode = PolicySchema.EncodeShareCode(cleanPolicy)

        response.ok = okApply == true
        response.policy = cleanPolicy
        response.fingerprint = PolicyEngine.GetFingerprint()
        response.shareCode = shareCode
        response.warnings = warnings or {}
        response.diffRows = diffRows
        response.diffCounts = diffCounts
        response.results = results
        return response
    end

    if mode == "instance" then
        local ft = tostring(request.fullType or (type(request.item) == "table" and request.item.fullType) or "")
        local entry = seededItemsMap[ft]
        if entry == nil and type(request.item) == "table" then
            entry = buildCatalogEntry(request.item)
            seededItemsMap[ft] = entry
            Registry.state.loaded = true
            Registry.state.stale = false
            Registry.state.catalog = { items = seededItemsMap, total = seededCount + 1 }
            MarketSense.Config.MasterList = seededItemsMap
            lastAppliedKey = nil
        end

        local sandboxTbl = type(request.sandbox) == "table" and request.sandbox or {}
        local worldSeed = type(request.worldGenSeed) == "string" and request.worldGenSeed or ""
        local wantedKey = policyApplyKey(request.policy, sandboxTbl, worldSeed)
        if wantedKey ~= lastAppliedKey then
            applyWorldGenSeed(worldSeed)
            _G.SandboxVars = { MarketSense = sandboxTbl }
            PolicyEngine.ApplyPolicy(request.policy or {})
            lastAppliedKey = wantedKey
        end

        local condRatio = math.max(0, math.min(1, tonumber(request.conditionRatio) or 1.0))
        local usesRatio = math.max(0, math.min(1, tonumber(request.usesRatio) or 1.0))
        local fluidRatio = math.max(0, math.min(1, tonumber(request.fluidRatio) or 1.0))
        local foodState = tostring(request.foodState or "fresh")

        local condMax = (entry and tonumber(entry.conditionMax) and entry.conditionMax > 0)
            and math.floor(entry.conditionMax + 0.5) or 100
        local currentCond = math.max(0, math.min(condMax, math.floor(condRatio * condMax + 0.5)))

        local catalogPrice = entry and tonumber(entry.price) or 0
        local cfg = MarketSense.ItemRuntimeConfig
        local impact = tonumber(cfg and cfg.pricing and cfg.pricing.conditionImpactMultiplier) or 1.0
        local minPrice = tonumber(cfg and cfg.pricing and cfg.pricing.minPrice) or 1

        local isFluidItem = entry ~= nil and (
            entry.isActualLiquid == true
            or entry.category == "Liquid"
            or entry.category == "Beverage"
            or (tonumber(entry.fluidCapacity) or 0) > 0
        )
        local hasComplexVessel = entry ~= nil and entry.vesselPricing ~= nil

        local instancePrice
        if isFluidItem or hasComplexVessel then
            -- Mirrors MarketSense liquid/vessel valuation offline: fluid fill scales
            -- liquid content while preserving empty-vessel baseline value, then applies
            -- condition/uses/food wear modifiers with the active conditionImpactMultiplier.
            local vesselFloorRatio = 0.22
            if entry.vesselPricing and type(entry.vesselPricing) == "table" then
                local state = tostring(entry.vesselPricing.vesselState or "")
                if state == "retained" then
                    vesselFloorRatio = 0.30
                elseif state == "sealed" then
                    vesselFloorRatio = 0.25
                end
            end
            local fillFactor = 1.0
            if isFluidItem then
                local rawFill = vesselFloorRatio + ((1.0 - vesselFloorRatio) * fluidRatio)
                fillFactor = math.max(0.05, math.min(1.5, 1.0 - ((1.0 - rawFill) * impact)))
            end
            local factor = fillFactor
            if condRatio < 0.999 then
                factor = factor * (1.0 - ((1.0 - math.max(0.05, condRatio)) * impact))
            end
            if usesRatio < 0.999 then
                factor = factor * (1.0 - ((1.0 - math.max(0.05, usesRatio)) * impact))
            end
            if foodState == "rotten" then
                factor = factor * math.max(0.05, 1.0 - (0.85 * impact))
            elseif foodState == "stale" and (entry.category == "Food" or entry.category == "Beverage") then
                factor = factor * math.max(0.10, 1.0 - (0.35 * impact))
            elseif foodState == "opened" and (entry.category == "Food" or entry.category == "Beverage") then
                local rawPenalty = tonumber(cfg and cfg.foodPricing and cfg.foodPricing.openedPenalty) or 0.72
                factor = factor * math.max(0.05, math.min(2.0, 1.0 - ((1.0 - rawPenalty) * impact)))
            end
            factor = math.max(0.05, math.min(1.5, factor))
            instancePrice = catalogPrice > 0 and math.max(minPrice, math.floor((catalogPrice * factor) + 0.5)) or 0
        else
            local mockItem = {
                getConditionMax = function() return condMax end,
                getCondition = function() return currentCond end,
                getCurrentUsesFloat = function() return usesRatio end,
                getUsedDelta = function() return usesRatio end,
                isRotten = function() return foodState == "rotten" end,
                isFresh = function() return foodState == "fresh" end,
                getFluidContainer = function() return nil end,
            }
            instancePrice = api.GetPriceForInstance(ft, mockItem)
            if foodState == "opened" and entry and entry.category == "Food" then
                local rawPenalty = tonumber(cfg and cfg.foodPricing and cfg.foodPricing.openedPenalty) or 0.72
                local mult = math.max(0.05, math.min(2.0, 1.0 - ((1.0 - rawPenalty) * impact)))
                instancePrice = math.max(minPrice, math.floor((instancePrice * mult) + 0.5))
            end
        end

        response.fullType = ft
        response.catalogPrice = catalogPrice
        response.instancePrice = instancePrice
        response.blocked = entry and entry.policyBlocked == true or false
        response.conditionMax = condMax
        response.currentCondition = currentCond
        response.hasFluid = isFluidItem
        response.fluidCapacity = entry and tonumber(entry.fluidCapacity) or 0
        response.fluidType = entry and tostring(entry.fluidType or "") or ""
        response.conditionImpactPercent = MarketSense.ItemRuntimeConfig
            and MarketSense.ItemRuntimeConfig.pricing
            and MarketSense.ItemRuntimeConfig.pricing.usedConditionImpactPercent or 100
        return response
    end

    if mode == "encode_world_policy" then
        local clean, warnings = PolicySchema.Sanitize(request.policy or {})
        local nextGen = math.max(1, math.floor(tonumber(request.generation) or 1))
        local slotName = (nextGen % 2 == 0) and "policy.a.bin" or "policy.b.bin"
        local encodedJson = Json.Encode(clean, PolicySchema.JSON_LIMITS) or "{}"
        local writer = BinaryCodec.newShardWriter({
            schemaVersion = PolicySchema.SCHEMA_VERSION,
            generation = nextGen,
            usesCatalog = false,
        })
        local sec = writer:beginSection(1, 0)
        sec:writeU16(PolicySchema.SCHEMA_VERSION)
        sec:writeString(encodedJson)
        local prep = writer:finalize()
        local tmpRel = "__tmp_world_policy.bin"
        local stream, sErr = Backend.openDataOutput(tmpRel)
        if not stream then
            response.ok = false
            response.error = tostring(sErr or "open_output_failed")
            return response
        end
        local bytesW = writer:writePrepared(stream, prep)
        stream:close()
        local rawBytes = mem.files[tmpRel] or ""
        mem.files[tmpRel] = nil
        local hexParts = {}
        for i = 1, #rawBytes do
            hexParts[i] = string.format("%02x", string.byte(rawBytes, i))
        end
        response.ok = true
        response.hex = table.concat(hexParts)
        response.bytesWritten = bytesW
        response.generation = nextGen
        response.slotName = slotName
        response.policy = clean
        response.fingerprint = PolicySchema.Fingerprint(clean)
        response.warnings = warnings or {}
        return response
    end

    response.ok = false
    response.error = "unknown_mode:" .. mode
    return response
end

-- Signal readiness on startup.
rawStdout:write("MSW_READY\n")
rawStdout:flush()

for line in io.lines() do
    if line ~= "" then
        local decoded, decErr = Json.Decode(line, JSON_LIMITS)
        if type(decoded) ~= "table" then
            local errJson = Json.Encode({ ok = false, error = "decode_failed:" .. tostring(decErr) }, JSON_LIMITS)
            rawStdout:write("MSW\t" .. errJson .. "\n")
            rawStdout:flush()
        elseif decoded.mode == "quit" then
            local byeJson = Json.Encode({ ok = true, quit = true }, JSON_LIMITS)
            rawStdout:write("MSW\t" .. byeJson .. "\n")
            rawStdout:flush()
            break
        else
            local okCall, resOrErr = pcall(handleRequest, decoded)
            local payload = okCall and resOrErr or { ok = false, error = tostring(resOrErr) }
            local encoded, encErr = Json.Encode(payload, JSON_LIMITS)
            if not encoded then
                encoded = Json.Encode({ ok = false, error = "encode_failed:" .. tostring(encErr) }, JSON_LIMITS)
            end
            rawStdout:write("MSW\t" .. encoded .. "\n")
            rawStdout:flush()
        end
    end
end
