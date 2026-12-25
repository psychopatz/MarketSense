-- MarketSense ItemAvailability record state and acquisition evidence helpers.
require "MarketSense/MS_Core"

local Core = MarketSense.Core
local Records = {}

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

local function trim(value)
    return Core.trim and Core.trim(value) or tostring(value or "")
end

local function lower(value)
    return string.lower(tostring(value or ""))
end

local function addUnique(list, value)
    value = trim(value)
    if value == "" then return end
    for _, existing in ipairs(list or {}) do
        if existing == value then return end
    end
    list[#list + 1] = value
end

local function copyList(source)
    local out = {}
    for _, value in ipairs(source or {}) do
        out[#out + 1] = value
    end
    return out
end

local function callValue(object, methodName, ...)
    if object == nil or type(methodName) ~= "string" then return nil end
    local method = object[methodName]
    if type(method) ~= "function" then return nil end
    -- This is the one Java-proxy boundary in the availability scanner. PZ
    -- exposes optional getters differently across versions, and a rejected
    -- Java call must not abort the rest of the availability scan.
    local ok, value = pcall(method, object, ...)
    return ok and value or nil
end

local function callBoolean(object, methodName)
    local value = callValue(object, methodName)
    if value == nil then return nil end
    if type(value) == "string" then
        local token = lower(value)
        if token == "false" or token == "0" or token == "no" then return false end
        if token == "true" or token == "1" or token == "yes" then return true end
    end
    return not not value
end

local function fullTypeOf(item)
    if item == nil then return "" end
    local fullType = callValue(item, "getFullName")
    if fullType == nil or trim(fullType) == "" then
        local moduleName = trim(callValue(item, "getModuleName"))
        local typeName = trim(callValue(item, "getName"))
        if moduleName ~= "" and typeName ~= "" then
            fullType = moduleName .. "." .. typeName
        end
    end
    return trim(fullType)
end

local function hasEntries(map)
    for _ in pairs(map or {}) do
        return true
    end
    return false
end

local function resolveItem(state, value)
    local token = trim(value)
    if token == "" then return nil, "" end

    local itemsByFullType = state.itemsByFullType or {}
    local itemsByName = state.itemsByName or {}
    local indexed = itemsByFullType[token]
    if indexed then return indexed, fullTypeOf(indexed) end
    if string.find(token, ".", 1, true) == nil then
        local baseItem = itemsByFullType["Base." .. token]
        if baseItem then return baseItem, fullTypeOf(baseItem) end
        local byName = itemsByName[token]
        if byName and #byName == 1 then
            return byName[1], fullTypeOf(byName[1])
        end
    end

    local item = Core.findScriptItem(token)
    if item then return item, fullTypeOf(item) end

    if string.find(token, "%.", 1, true) == nil then
        item = Core.findScriptItem("Base." .. token)
        if item then return item, fullTypeOf(item) end
    end

    return nil, ""
end

local function ensureRecord(state, fullType)
    local record = state.records[fullType]
    if record then return record end
    record = {
        fullType = fullType,
        channels = {},
        references = {},
        exclusions = {},
        engineSignals = {},
        lootSources = {},
        lootEntryCount = 0,
        lootWeightedEntryCount = 0,
        lootWeightSum = 0,
        lootRelativeWeightSum = 0,
    }
    state.records[fullType] = record
    return record
end

local function addChannel(state, fullType, channel, reference)
    fullType = trim(fullType)
    channel = trim(channel)
    if fullType == "" or channel == "" then return end

    local record = ensureRecord(state, fullType)
    record.channels[channel] = true
    addUnique(record.references, reference or ("runtime:" .. channel))
end

local function addLootEvidence(state, fullType, source, reference, weight, relativeWeight)
    fullType = trim(fullType)
    if fullType == "" then return end

    local record = ensureRecord(state, fullType)
    addChannel(state, fullType, "loot", reference or ("runtime:" .. tostring(source or "loot")))
    source = trim(source)
    if source ~= "" then record.lootSources[source] = true end
    record.lootEntryCount = (record.lootEntryCount or 0) + 1

    weight = tonumber(weight)
    if weight ~= nil and weight >= 0 then
        record.lootWeightedEntryCount = (record.lootWeightedEntryCount or 0) + 1
        record.lootWeightSum = (record.lootWeightSum or 0) + weight
        relativeWeight = tonumber(relativeWeight)
        if relativeWeight ~= nil and relativeWeight >= 0 then
            record.lootRelativeWeightSum = (record.lootRelativeWeightSum or 0) + relativeWeight
        end
    end
end

-- Offline evaluator bridge: import lazily from get() after real PZ
-- distributions are scanned so real distributions remain authoritative.
local function importProjectedLootEvidence(state, item)
    local imported = callValue(item, "getMarketSenseLootEvidence")
    if type(imported) ~= "table" or imported.status ~= "observed" then return end

    local entryCount = tonumber(imported.entryCount) or 0
    local fullType = fullTypeOf(item)
    if fullType == "" or entryCount <= 0 then return end

    local record = ensureRecord(state, fullType)
    if (tonumber(record.lootEntryCount) or 0) > 0 then return end

    addChannel(state, fullType, "loot", "offline:" .. tostring(imported.source or "loot_distribution"))
    local references = imported.references
    if type(references) == "table" then
        for _, reference in ipairs(references) do
            addUnique(record.references, reference)
        end
    end

    local sourceCount = math.max(1, tonumber(imported.sourceCount) or 1)
    for index = 1, sourceCount do
        record.lootSources["imported:" .. tostring(index)] = true
    end
    record.lootEntryCount = entryCount
    record.lootWeightedEntryCount = tonumber(imported.weightedEntryCount) or 0
    record.lootWeightSum = tonumber(imported.weightSum) or 0
    record.lootRelativeWeightSum = tonumber(imported.relativeWeight) or 0
end

local function addExclusion(state, fullType, reason)
    fullType = trim(fullType)
    if fullType == "" then return end
    addUnique(ensureRecord(state, fullType).exclusions, reason)
end

local function addEngineSignal(state, fullType, signal)
    local record = ensureRecord(state, fullType)
    addUnique(record.engineSignals, signal)
end

local function lootRarity(record)
    local entries = tonumber(record and record.lootEntryCount) or 0
    local sources = 0
    for _ in pairs(record and record.lootSources or {}) do sources = sources + 1 end

    if entries <= 0 then
        return "Common", "fallback_default", 0.20, {
            status = "not_detected",
            rarity = "Common",
            source = "fallback_default",
            confidence = 0.20,
            sourceCount = sources,
            entryCount = 0,
            weightedEntryCount = 0,
            weightSum = 0,
            relativeWeight = 0,
        }
    end

    local weighted = tonumber(record.lootWeightedEntryCount) or 0
    local relative = tonumber(record.lootRelativeWeightSum) or 0
    local averageRelative = weighted > 0 and relative / weighted or nil
    -- Missing chance proves presence only; do not call an unweighted entry Rare.
    local rareWeight = averageRelative ~= nil and averageRelative <= 0.10
    local uncommonWeight = averageRelative == nil or averageRelative <= 0.25
    local rarity = "Common"
    if entries <= 1 and sources <= 1 and rareWeight then
        rarity = "Rare"
    elseif entries <= 4 and sources <= 2 and uncommonWeight then
        rarity = "Uncommon"
    end

    local confidence = math.min(0.96, 0.62 + 0.06 * math.min(sources, 3)
        + 0.03 * math.min(entries, 4))
    return rarity, "loot_distribution", confidence, {
        status = "observed",
        rarity = rarity,
        source = "loot_distribution",
        confidence = confidence,
        sourceCount = sources,
        entryCount = entries,
        weightedEntryCount = weighted,
        weightSum = tonumber(record.lootWeightSum) or 0,
        relativeWeight = relative,
        averageRelativeWeight = averageRelative,
    }
end

Records.collectionSize = collectionSize
Records.collectionValue = collectionValue
Records.timestampMs = timestampMs
Records.budgetReached = budgetReached
Records.trim = trim
Records.lower = lower
Records.addUnique = addUnique
Records.copyList = copyList
Records.callValue = callValue
Records.callBoolean = callBoolean
Records.fullTypeOf = fullTypeOf
Records.hasEntries = hasEntries
Records.resolveItem = resolveItem
Records.ensureRecord = ensureRecord
Records.addChannel = addChannel
Records.addLootEvidence = addLootEvidence
Records.importProjectedLootEvidence = importProjectedLootEvidence
Records.addExclusion = addExclusion
Records.addEngineSignal = addEngineSignal
Records.lootRarity = lootRarity

return Records
