-- MarketSense ItemsRegistry build facade: generation stepping, merge, and catalog write.
local PC_Util = require "PsychopatzCore/Collections/PC_Util"
local Shared = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_Shared"
local ModOriginResolver = require "MarketSense/MS_ModOriginResolver"
local IO = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_IO"
local Availability = require "MarketSense/MS_ItemAvailability"
local Audit = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_BuildAudit"
local Entries = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_BuildEntries"

local function _sortGroupItem(left, right)
    return tostring(left.item) < tostring(right.item)
end

local Build = {}
local Registry = Shared.Registry
local Core = Shared.Core
local TagUtils = Shared.TagUtils
local Config = Shared.Config
local Pricing = Shared.Pricing

Build.applyRuntimeOverride = Entries.applyRuntimeOverride
Build.buildLiveEntry = Entries.buildLiveEntry

local function liveItems()
    if type(getAllItems) ~= "function" then return nil end
    return getAllItems()
end

local function collectionSize(collection)
    if collection == nil then return 0 end
    if type(collection) == "table" then
        if type(collection.size) == "function" then
            local value = collection.size(collection)
            return math.max(0, tonumber(value) or 0)
        end
        return #collection
    end
    local size = collection.size
    if type(size) == "function" then
        local value = size(collection)
        return math.max(0, tonumber(value) or 0)
    end
    return 0
end

local function collectionValue(collection, index)
    if collection == nil then return nil end
    local get = collection.get
    if type(get) == "function" then
        return get(collection, index)
    end
    if type(collection) == "table" then
        return collection[index + 1]
    end
    return nil
end

local function timestampMs()
    if type(getTimestampMs) ~= "function" then return nil end
    return tonumber(getTimestampMs())
end

local function budgetReached(startedAt, maxMs, processed, maxItems)
    if processed >= maxItems then return true end
    if startedAt == nil or maxMs == nil then return false end
    local now = timestampMs()
    return now ~= nil and now - startedAt >= maxMs
end

local function initializeRuntimeRules()
    local runtimeRules = Shared.ensureRuntimeRules()
    if runtimeRules and runtimeRules.loadFromFile then
        runtimeRules.loadFromFile(false)
    end
    return runtimeRules
end

function Build.getLiveItems()
    return liveItems()
end

function Build.getLiveItemCount()
    return collectionSize(liveItems())
end

function Build.beginGeneration(allItems)
    allItems = allItems or liveItems()
    if allItems == nil then
        return {
            allItems = nil,
            total = 0,
            index = 0,
            generated = {},
            phase = "done",
            done = true,
            invalid = true,
        }
    end

    local job = {
        allItems = allItems,
        total = collectionSize(allItems),
        index = 0,
        generated = {},
        foodAudit = Registry.WRITE_PREBUILD_AUDIT and {} or nil,
        phase = "availability",
        done = false,
        runtimeRules = initializeRuntimeRules(),
    }
    job.availabilityJob = Availability.beginRebuild(allItems)
    return job
end

local function collectOneItem(job, scriptItem)
    local ctx = MarketSense.PropertyReader.buildContext(scriptItem)
    if not ctx or not ctx.fullType or ctx.fullType == "" then return end

    local syntheticSkip, syntheticReason = Shared.shouldSkipSyntheticContext(ctx)
    local availability = Availability.get(ctx.fullType)
    local availabilitySkip = availability.status ~= "obtainable"
    local runtimeRules = job.runtimeRules
    local skip = syntheticSkip
        or availabilitySkip
        or (runtimeRules and runtimeRules.shouldSkip and runtimeRules.shouldSkip(ctx.fullType) or false)
    if skip then
        local reason = syntheticSkip and (syntheticReason or "synthetic")
            or availabilitySkip and (availability.reason or availability.status)
            or "runtime rule"
        Shared.debugLog("Skipped item during MarketSense catalog generation: " .. tostring(ctx.fullType) .. " (" .. tostring(reason) .. ")")
        return
    end

    local tagInfo = MarketSense.AutoTag.generate(ctx)
    local snapshot = Pricing.calculateIntrinsicSnapshot(ctx, false, nil, {
        tagInfo = tagInfo,
    })
    if type(snapshot) ~= "table" then return end
    local baseData = {
        item = ctx.fullType,
        intrinsicScore = snapshot.intrinsicScore,
        basePrice = snapshot.intrinsicScore,
        rawScore = snapshot.rawScore,
        tags = TagUtils.unique(snapshot.tags or { snapshot.primary }),
        stockRange = snapshot.stockRange or Shared.getBaseStock(ctx),
        vesselPricing = snapshot.vesselPricing,
        isActualLiquid = snapshot.isActualLiquid,
        foodState = snapshot.foodState,
        isConservedBundle = snapshot.isConservedBundle == true,
    }
    local liveData = Build.applyRuntimeOverride(ctx.fullType, baseData, runtimeRules)
    local primary = Shared.getPrimaryTag(liveData.tags)
    local fileEntry = Shared.toFileEntry(primary, liveData.tags)
    local intrinsicPrimary = Shared.getPrimaryTag(snapshot.tags)
    local intrinsicFileEntry = Shared.toFileEntry(intrinsicPrimary, snapshot.tags)
    local origin = Shared.getOriginFromContext(ctx)
    if job.foodAudit then
        local auditEntry = Audit.collectFoodAuditEntry(ctx, tagInfo, primary, fileEntry)
        if auditEntry then job.foodAudit[#job.foodAudit + 1] = auditEntry end
    end

    job.generated[ctx.fullType] = {
        item = ctx.fullType,
        -- Persist only the definition-derived snapshot; runtime rules reapply on load.
        intrinsicScore = snapshot.intrinsicScore,
        basePrice = snapshot.intrinsicScore,
        rawScore = snapshot.rawScore,
        tags = TagUtils.unique(snapshot.tags or { snapshot.primary }),
        stockRange = {
            min = math.max(0, tonumber(snapshot.stockRange and snapshot.stockRange.min) or 0),
            max = math.max(0, tonumber(snapshot.stockRange and snapshot.stockRange.max) or 0),
        },
        availability = availability,
        origin = origin,
        root = intrinsicFileEntry.root,
        category = snapshot.category,
        subcategory = snapshot.subcategory,
        leaf = snapshot.leaf,
        primary = intrinsicPrimary,
        primaryPrefix = intrinsicFileEntry.primaryPrefix,
        vesselPricing = Core.deepCopy(snapshot.vesselPricing),
        isActualLiquid = snapshot.isActualLiquid == true,
        foodState = snapshot.foodState,
        isConservedBundle = snapshot.isConservedBundle == true,
        path = intrinsicFileEntry.path,
    }
end

function Build.stepGeneration(job, maxItems, maxMs)
    if type(job) ~= "table" or job.done then return true end
    maxItems = math.max(1, math.floor(tonumber(maxItems) or 1))
    maxMs = tonumber(maxMs)
    local startedAt = maxMs and timestampMs() or nil

    if job.phase == "availability" then
        if not Availability.stepRebuild(job.availabilityJob, maxItems, maxMs) then
            return false
        end
        job.phase = "items"
        return false
    end

    if job.phase == "items" then
        local processed = 0
        while job.index < job.total and not budgetReached(startedAt, maxMs, processed, maxItems) do
            local scriptItem = collectionValue(job.allItems, job.index)
            job.index = job.index + 1
            processed = processed + 1
            if scriptItem ~= nil then
                collectOneItem(job, scriptItem)
            end
        end
        if job.index < job.total then return false end
        if job.foodAudit then
            IO.writeFile(Registry.AUDIT_PATH, Audit.serializeFoodAudit(job.foodAudit))
        end
        job.phase = "done"
        job.done = true
        return true
    end

    job.done = true
    return true
end

function Build.collectGeneratedItems()
    local job = Build.beginGeneration()
    while not Build.stepGeneration(job, math.max(1, job.total)) do end
    return job.generated
end

function Build.mergeStoredAndGenerated(storedItems, generatedItems, activeState)
    local merged = {}

    for fullType, entry in pairs(storedItems or {}) do
        if not Shared.isOriginActive(entry.origin, activeState.activeModSet) then
            merged[fullType] = entry
        end
    end

    for fullType, entry in pairs(generatedItems or {}) do
        merged[fullType] = entry
    end

    return merged
end

function Build.groupForWrite(itemsByFullType)
    local grouped = {}

    for fullType, entry in pairs(itemsByFullType or {}) do
        local fileEntry = Shared.toFileEntry(entry.primary, entry.tags)
        local path = entry.path or fileEntry.path
        local root = entry.root or fileEntry.root or fileEntry.category
        local category = entry.category or fileEntry.category
        local subcategory = entry.subcategory or fileEntry.subcategory
        local leaf = entry.leaf or fileEntry.leaf or "General"
        local primaryPrefix = entry.primaryPrefix or fileEntry.primaryPrefix or entry.primary

        grouped[path] = grouped[path] or {
            root = root,
            category = category,
            subcategory = subcategory,
            leaf = leaf,
            primaryPrefix = primaryPrefix,
            groups = {},
        }

        local groupKey = tostring(entry.origin or "Vanilla") .. "\31" .. Shared.join(entry.tags or {}, "|")
        local bucket = grouped[path].groups[groupKey]
        if not bucket then
            bucket = {
                origin = entry.origin or "Vanilla",
                tags = TagUtils.unique(entry.tags or {}),
                items = {},
            }
            grouped[path].groups[groupKey] = bucket
        end

        bucket.items[#bucket.items + 1] = {
            item = fullType,
            intrinsicScore = tonumber(entry.intrinsicScore or entry.basePrice)
                or (Config.pricing.minPrice or 1),
            stockMin = tonumber(entry.stockRange and entry.stockRange.min) or 0,
            stockMax = tonumber(entry.stockRange and entry.stockRange.max) or 0,
            vesselPricing = Core.deepCopy(entry.vesselPricing),
            isActualLiquid = entry.isActualLiquid == true,
            foodState = entry.foodState,
            isConservedBundle = entry.isConservedBundle == true,
        }
    end

    return grouped
end

function Build.writeCatalog(grouped, activeState, sourceManifestHash)
    local timestamp = Shared.getTimestamp()
    local flatGroups = {}
    local itemTotal = 0

    for _, payload in pairs(grouped or {}) do
        local keys = {}
        for groupKey in pairs(payload.groups or {}) do
            keys[#keys + 1] = groupKey
        end
        PC_Util.sort(keys)

        for _, groupKey in ipairs(keys) do
            local group = payload.groups[groupKey]
            PC_Util.sort(group.items, _sortGroupItem)
            local rows = {}
            for i = 1, #group.items do
                local row = group.items[i]
                local v = row.vesselPricing
                local vesselCopy = nil
                if type(v) == "table" and tostring(v.vesselName or "") ~= "" then
                    vesselCopy = {
                        vesselName = tostring(v.vesselName or ""),
                        vesselState = tostring(v.vesselState or v.state or ""),
                        capacity = tonumber(v.capacity) or 0,
                        weight = tonumber(v.weight) or 0,
                        vesselFullType = tostring(v.vesselFullType or ""),
                        vesselProfile = tostring(v.vesselProfile or ""),
                        source = tostring(v.source or ""),
                        model = tostring(v.model or ""),
                    }
                end
                rows[i] = {
                    tostring(row.item or ""),
                    tonumber(row.intrinsicScore) or 0,
                    math.max(0, math.floor(tonumber(row.stockMin) or 0)),
                    math.max(0, math.floor(tonumber(row.stockMax) or 0)),
                    vesselCopy,
                    row.isActualLiquid == true,
                    row.foodState,
                    row.isConservedBundle == true,
                }
                itemTotal = itemTotal + 1
            end
            flatGroups[#flatGroups + 1] = {
                root = payload.root or payload.category or "Misc",
                category = payload.category or "Misc",
                subcategory = payload.subcategory or "General",
                leaf = payload.leaf or "General",
                primaryPrefix = payload.primaryPrefix or ((payload.category or "Misc") .. "." .. (payload.subcategory or "General") .. "." .. (payload.leaf or "General")),
                origin = group.origin or "Vanilla",
                tags = group.tags or {},
                items = rows,
            }
        end
    end

    IO.sortGroupEntries(flatGroups)

    local flatItemsForSummary = {}
    for gIdx = 1, #flatGroups do
        local g = flatGroups[gIdx]
        for iIdx = 1, #(g.items or {}) do
            local r = g.items[iIdx]
            flatItemsForSummary[r[1]] = {
                origin = g.origin,
                category = g.category,
                tags = g.tags,
                intrinsicScore = r[2],
            }
        end
    end
    local modsSummary = ModOriginResolver.buildModSummaryTable(flatItemsForSummary)

    local catalogData = {
        schemaVersion = Registry.SCHEMA_VERSION,
        generatorVersion = Registry.GENERATOR_VERSION,
        pricingHeuristicVersion = Registry.PRICING_HEURISTIC_VERSION,
        generatedAt = timestamp,
        activeModsHash = activeState.activeModsHash,
        signatureVersion = Registry.SIGNATURE_VERSION,
        gameVersion = activeState.gameVersion or "",
        sourceManifestHash = tostring(sourceManifestHash or Shared.stableHash({
            tostring(activeState and activeState.activeModsHash or ""),
            tostring(timestamp),
        })),
        intrinsicConfigHash = Shared.buildIntrinsicConfigHash(),
        activeMods = Shared.copyArray(activeState.activeMods),
        groups = flatGroups,
        mods = modsSummary,
        itemTotal = itemTotal,
    }

    local ok = IO.saveCatalog(catalogData)
    if not ok then
        return nil
    end
    return catalogData
end

return Build
