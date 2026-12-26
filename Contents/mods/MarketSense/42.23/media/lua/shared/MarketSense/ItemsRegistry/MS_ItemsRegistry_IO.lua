-- Unified PsychopatzCore ModStorage (PZS1 v2 binary shard) persistence for
-- MarketSense's runtime item catalog: local/marketsense/catalog.{a,b}.bin.
-- Single A/B double-buffered CRC32-verified file with string interning (zero
-- direct getModStorage() calls).

local PC_Util = require "PsychopatzCore/Collections/PC_Util"
local Shared = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_Shared"
local ModOriginResolver = require "MarketSense/MS_ModOriginResolver"
local StoreManager = require "PsychopatzCore/Storage/PsychopatzStoreManager"
local Backend = require "PsychopatzCore/Storage/PsychopatzStorageBackend"

local IO = {}
local Registry = Shared.Registry
local Core = Shared.Core
local TagUtils = Shared.TagUtils
local Config = Shared.Config

local SKIP_UNCHANGED_OPTS = { skipIfUnchanged = true }

local function compareGroupEntries(left, right)
    local leftOrder = Shared.CATEGORY_ORDER[left.root or left.category] or 999
    local rightOrder = Shared.CATEGORY_ORDER[right.root or right.category] or 999
    if leftOrder ~= rightOrder then return leftOrder < rightOrder end
    local lRoot = tostring(left.root or left.category or "")
    local rRoot = tostring(right.root or right.category or "")
    if lRoot ~= rRoot then return lRoot < rRoot end
    local lSub = tostring(left.subcategory or "")
    local rSub = tostring(right.subcategory or "")
    if lSub ~= rSub then return lSub < rSub end
    local lLeaf = tostring(left.leaf or "")
    local rLeaf = tostring(right.leaf or "")
    if lLeaf ~= rLeaf then return lLeaf < rLeaf end
    local lOrigin = tostring(left.origin or "")
    local rOrigin = tostring(right.origin or "")
    if lOrigin ~= rOrigin then return lOrigin < rOrigin end
    return tostring(left.primaryPrefix or "") < tostring(right.primaryPrefix or "")
end

local function ensureStoreRegistered()
    local storeId = Registry.STORE_ID or "marketsense.catalog"
    if not StoreManager.getStore(storeId) then
        StoreManager.registerStore({
            storeId = storeId,
            namespace = Registry.STORE_NAMESPACE or "marketsense",
            scope = "local",
            baseName = Registry.STORE_BASE_NAME or "catalog",
            schemaVersion = Registry.SCHEMA_VERSION,
            usesCatalog = false,
            clientLocal = true,
            priority = 70,
        })
    end
    return storeId
end

function IO.sortGroupEntries(groups)
    PC_Util.sort(groups, compareGroupEntries)
end

function IO.encodeCatalog(writer, payload)
    local sec = writer:beginSection(1, 0)
    sec:writeU16(tonumber(payload.schemaVersion) or Registry.SCHEMA_VERSION)
    sec:writeU16(tonumber(payload.generatorVersion) or Registry.GENERATOR_VERSION)
    sec:writeU16(tonumber(payload.pricingHeuristicVersion) or Registry.PRICING_HEURISTIC_VERSION)
    sec:writeString(tostring(payload.generatedAt or ""))
    sec:writeString(tostring(payload.activeModsHash or ""))
    sec:writeString(tostring(payload.signatureVersion or Registry.SIGNATURE_VERSION))
    sec:writeString(tostring(payload.gameVersion or ""))
    sec:writeString(tostring(payload.sourceManifestHash or ""))
    sec:writeString(tostring(payload.intrinsicConfigHash or ""))

    local mods = payload.activeMods or {}
    sec:writeU16(#mods)
    for index = 1, #mods do
        sec:writeInterned(tostring(mods[index] or ""))
    end

    local groups = payload.groups or {}
    sec:writeU16(#groups)
    for gIdx = 1, #groups do
        local group = groups[gIdx]
        sec:writeInterned(tostring(group.root or group.category or "Misc"))
        sec:writeInterned(tostring(group.category or "Misc"))
        sec:writeInterned(tostring(group.subcategory or "General"))
        sec:writeInterned(tostring(group.leaf or "General"))
        sec:writeInterned(tostring(group.primaryPrefix or ""))
        sec:writeInterned(tostring(group.origin or "Vanilla"))

        local tags = group.tags or {}
        sec:writeU8(math.min(255, #tags))
        for tIdx = 1, math.min(255, #tags) do
            sec:writeInterned(tostring(tags[tIdx] or ""))
        end

        local items = group.items or {}
        sec:writeU16(#items)
        for iIdx = 1, #items do
            local row = items[iIdx]
            sec:writeString(tostring(row[1] or ""))
            sec:writeF32(tonumber(row[2]) or 0)
            sec:writeU16(math.max(0, math.min(65535, math.floor(tonumber(row[3]) or 0))))
            sec:writeU16(math.max(0, math.min(65535, math.floor(tonumber(row[4]) or 0))))
            local v = row[5]
            local hasVessel = type(v) == "table" and tostring(v.vesselName or "") ~= ""
            sec:writeBool(hasVessel)
            if hasVessel then
                sec:writeInterned(tostring(v.vesselName or ""))
                sec:writeInterned(tostring(v.vesselState or v.state or ""))
                sec:writeF32(tonumber(v.capacity) or 0)
                sec:writeF32(tonumber(v.weight) or 0)
                sec:writeInterned(tostring(v.vesselFullType or ""))
                sec:writeInterned(tostring(v.vesselProfile or ""))
                sec:writeInterned(tostring(v.source or ""))
                sec:writeInterned(tostring(v.model or ""))
            end
            sec:writeBool(row[6] == true)
            sec:writeInterned(row[7] ~= nil and tostring(row[7]) or nil)
            sec:writeBool(row[8] == true)
        end
    end

    local modList = ModOriginResolver.sortedModList(payload.mods)
    sec:writeU16(#modList)
    for mIdx = 1, #modList do
        local m = modList[mIdx]
        sec:writeInterned(tostring(m.id or "Vanilla"))
        sec:writeString(tostring(m.displayName or m.id or "Vanilla"))
        local mModules = m.modules or {}
        sec:writeU8(math.min(255, #mModules))
        for modIdx = 1, math.min(255, #mModules) do
            sec:writeInterned(tostring(mModules[modIdx] or ""))
        end
        sec:writeU32(math.max(0, math.floor(tonumber(m.itemCount) or 0)))
        sec:writeU32(math.max(0, math.floor(tonumber(m.obtainableCount) or 0)))
        sec:writeU32(math.max(0, math.floor(tonumber(m.improvisedCount) or 0)))
        sec:writeU32(math.max(0, math.floor(tonumber(m.noveltyCount) or 0)))
        sec:writeU32(math.max(0, math.floor(tonumber(m.flaggedCount) or 0)))
        sec:writeF32(tonumber(m.minPrice) or 0)
        sec:writeF32(tonumber(m.medianPrice) or 0)
        sec:writeF32(tonumber(m.maxPrice) or 0)
        local catKeys = {}
        for cat in pairs(m.categoryCounts or {}) do
            catKeys[#catKeys + 1] = tostring(cat)
        end
        PC_Util.sort(catKeys, PC_Util.compareStringAsc)
        sec:writeU8(math.min(255, #catKeys))
        for cIdx = 1, math.min(255, #catKeys) do
            local cKey = catKeys[cIdx]
            sec:writeInterned(cKey)
            sec:writeU32(math.max(0, math.floor(tonumber(m.categoryCounts[cKey]) or 0)))
        end
    end
end

function IO.decodeCatalog(reader)
    local schemaVersion = reader:readU16()
    local generatorVersion = reader:readU16()
    local pricingHeuristicVersion = reader:readU16()
    local generatedAt = reader:readString() or ""
    local activeModsHash = reader:readString() or ""
    local signatureVersion = reader:readString() or ""
    local gameVersion = reader:readString() or ""
    local sourceManifestHash = reader:readString() or ""
    local intrinsicConfigHash = reader:readString() or ""

    local modCount = reader:readU16()
    local activeMods = {}
    for index = 1, modCount do
        activeMods[index] = reader:readInterned() or ""
    end

    local groupCount = reader:readU16()
    local groups = {}
    local itemTotal = 0
    for gIdx = 1, groupCount do
        local root = reader:readInterned() or "Misc"
        local category = reader:readInterned() or "Misc"
        local subcategory = reader:readInterned() or "General"
        local leaf = reader:readInterned() or "General"
        local primaryPrefix = reader:readInterned() or ""
        local origin = reader:readInterned() or "Vanilla"

        local tagCount = reader:readU8()
        local tags = {}
        for tIdx = 1, tagCount do
            tags[tIdx] = reader:readInterned() or ""
        end

        local itemCount = reader:readU16()
        local items = {}
        for iIdx = 1, itemCount do
            local fullType = reader:readString() or ""
            local intrinsicScore = reader:readF32()
            local stockMin = reader:readU16()
            local stockMax = reader:readU16()
            local vesselPricing = nil
            if reader:readBool() then
                vesselPricing = {
                    vesselName = reader:readInterned() or "",
                    vesselState = reader:readInterned() or "",
                    capacity = reader:readF32(),
                    weight = reader:readF32(),
                    vesselFullType = reader:readInterned() or "",
                    vesselProfile = reader:readInterned() or "",
                    source = reader:readInterned() or "",
                    model = reader:readInterned() or "",
                }
            end
            local isActualLiquid = reader:readBool()
            local foodState = reader:readInterned()
            local isConservedBundle = schemaVersion >= 8 and reader:readBool() or false
            items[iIdx] = {
                fullType,
                intrinsicScore,
                stockMin,
                stockMax,
                vesselPricing,
                isActualLiquid,
                foodState,
                isConservedBundle,
            }
            itemTotal = itemTotal + 1
        end

        groups[gIdx] = {
            root = root,
            category = category,
            subcategory = subcategory,
            leaf = leaf,
            primaryPrefix = primaryPrefix,
            origin = origin,
            tags = tags,
            items = items,
        }
    end

    local modsMap = {}
    if schemaVersion >= 7 then
        local modMetaCount = reader:readU16()
        for _ = 1, modMetaCount do
            local mId = reader:readInterned() or "Vanilla"
            local mDisplay = reader:readString() or mId
            local mModCount = reader:readU8()
            local mModules = {}
            for mIdx = 1, mModCount do
                mModules[mIdx] = reader:readInterned() or ""
            end
            local mItemCount = reader:readU32()
            local mObtainable = reader:readU32()
            local mImprovised = reader:readU32()
            local mNovelty = reader:readU32()
            local mFlagged = reader:readU32()
            local mMinPrice = reader:readF32()
            local mMedianPrice = reader:readF32()
            local mMaxPrice = reader:readF32()
            local cCount = reader:readU8()
            local catCounts = {}
            for _ = 1, cCount do
                local cKey = reader:readInterned() or "Misc"
                catCounts[cKey] = reader:readU32()
            end
            modsMap[mId] = {
                id = mId,
                displayName = mDisplay,
                modules = mModules,
                itemCount = mItemCount,
                obtainableCount = mObtainable,
                improvisedCount = mImprovised,
                noveltyCount = mNovelty,
                flaggedCount = mFlagged,
                minPrice = mMinPrice,
                medianPrice = mMedianPrice,
                maxPrice = mMaxPrice,
                categoryCounts = catCounts,
            }
        end
    end

    return {
        schemaVersion = schemaVersion,
        generatorVersion = generatorVersion,
        pricingHeuristicVersion = pricingHeuristicVersion,
        generatedAt = generatedAt,
        activeModsHash = activeModsHash,
        signatureVersion = signatureVersion,
        gameVersion = gameVersion,
        sourceManifestHash = sourceManifestHash,
        intrinsicConfigHash = intrinsicConfigHash,
        activeMods = activeMods,
        groups = groups,
        mods = modsMap,
        itemTotal = itemTotal,
    }
end

function IO.saveCatalog(payload)
    if not Backend.isAvailable() then
        Shared.log("Warn", "Core ModStorage unavailable; cannot persist MarketSense catalog shard ("
            .. tostring(Registry.OUTPUT_HINT) .. ").")
        return false, "storage_unavailable"
    end
    local storeId = ensureStoreRegistered()
    local ok, err = StoreManager.commitShard(storeId, nil, nil, function(writer)
        IO.encodeCatalog(writer, payload)
    end, SKIP_UNCHANGED_OPTS)
    if not ok then
        Shared.log("Warn", "Failed to persist MarketSense catalog shard: " .. tostring(err))
        return false, err
    end
    return true
end

function IO.loadCatalog()
    if not Backend.isAvailable() then
        return nil, "storage_unavailable"
    end
    local storeId = ensureStoreRegistered()
    local data, status = StoreManager.loadShard(storeId, nil, nil, IO.decodeCatalog)
    if type(data) ~= "table" then
        return nil, status or "missing"
    end
    return data, status
end

function IO.loadStoredItems(catalogData)
    local items = {}
    for _, group in ipairs(catalogData and catalogData.groups or {}) do
        local tags = TagUtils.unique(group.tags or {})
        local primary = Shared.getPrimaryTag(tags)
        for _, row in ipairs(group.items or {}) do
            local fullType = tostring(row[1] or "")
            if fullType ~= "" then
                local score = tonumber(row[2]) or (Config.pricing.minPrice or 1)
                items[fullType] = {
                    item = fullType,
                    intrinsicScore = score,
                    basePrice = score,
                    rawScore = score,
                    tags = Shared.copyArray(tags),
                    stockRange = {
                        min = math.max(0, tonumber(row[3]) or 0),
                        max = math.max(0, tonumber(row[4]) or 0),
                    },
                    origin = group.origin or "Vanilla",
                    root = group.root or group.category,
                    category = group.category,
                    subcategory = group.subcategory,
                    leaf = group.leaf,
                    primary = primary,
                    primaryPrefix = group.primaryPrefix,
                    vesselPricing = Core.deepCopy(row[5]),
                    isActualLiquid = row[6] == true,
                    foodState = row[7],
                }
            end
        end
    end
    return items
end

function IO.validateCatalog(catalogData, activeState, expectedIntrinsicHash)
    if type(catalogData) ~= "table" then
        return false, "missing"
    end
    if tonumber(catalogData.schemaVersion) ~= Registry.SCHEMA_VERSION then
        return false, "schema"
    end
    if tonumber(catalogData.generatorVersion) ~= Registry.GENERATOR_VERSION then
        return false, "generator"
    end
    if tostring(catalogData.activeModsHash or "") ~= tostring(activeState.activeModsHash or "") then
        return false, "mods"
    end
    if tostring(catalogData.signatureVersion or "") ~= Registry.SIGNATURE_VERSION then
        return false, "signatures"
    end
    if tonumber(catalogData.pricingHeuristicVersion) ~= Registry.PRICING_HEURISTIC_VERSION then
        return false, "pricing"
    end
    local intrinsicHash = expectedIntrinsicHash or Shared.buildIntrinsicConfigHash()
    if tostring(catalogData.intrinsicConfigHash or "") ~= tostring(intrinsicHash) then
        return false, "intrinsic-config"
    end
    if activeState.gameVersion and Shared.trim(catalogData.gameVersion or "") ~= ""
        and tostring(catalogData.gameVersion) ~= tostring(activeState.gameVersion)
    then
        return false, "game"
    end
    if Shared.trim(catalogData.sourceManifestHash or "") == "" then
        return false, "manifest"
    end
    if type(catalogData.groups) ~= "table" or #catalogData.groups == 0 then
        return false, "empty"
    end
    return true, "ok"
end

return IO
