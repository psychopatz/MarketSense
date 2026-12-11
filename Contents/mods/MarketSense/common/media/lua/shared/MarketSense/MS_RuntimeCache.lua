require "MarketSense/MS_Core"

MarketSense = MarketSense or {}
MarketSense.RuntimeCache = MarketSense.RuntimeCache or {
    details = {},
    contexts = {},
    missing = {},
    detailOrder = {},
    detailHead = 1,
    detailTail = 0,
    detailStamps = {},
    detailClock = 0,
    detailCount = 0,
    detailLimit = 512,
    stats = {
        detailHits = 0,
        detailMisses = 0,
        evaluations = 0,
        instanceRequests = 0,
        queuedItems = 0,
        failures = 0,
    },
    built = false,
    pricingRevision = 0,
}

local Cache = MarketSense.RuntimeCache
local Core = MarketSense.Core

Cache.stats = Cache.stats or {}
Cache.stats.detailHits = Cache.stats.detailHits or 0
Cache.stats.detailMisses = Cache.stats.detailMisses or 0
Cache.stats.evaluations = Cache.stats.evaluations or 0
Cache.stats.instanceRequests = Cache.stats.instanceRequests or 0
Cache.stats.queuedItems = Cache.stats.queuedItems or 0
Cache.stats.failures = Cache.stats.failures or 0

local function currentPricingRevision()
    local config = MarketSense.ItemRuntimeConfig
    return tonumber(config and config.pricingRevision) or 0
end

local function touchDetail(fullType, isNewEntry)
    Cache.detailClock = (Cache.detailClock or 0) + 1
    Cache.detailStamps = Cache.detailStamps or {}
    Cache.detailStamps[fullType] = Cache.detailClock

    local order = Cache.detailOrder or {}
    local head = Cache.detailHead or 1
    local tail = (Cache.detailTail or 0) + 1
    order[tail] = { key = fullType, stamp = Cache.detailClock }
    Cache.detailOrder = order
    Cache.detailTail = tail

    if isNewEntry then
        Cache.detailCount = (Cache.detailCount or 0) + 1
    end

    local limit = math.max(32, math.floor(tonumber(Cache.detailLimit) or 512))
    while (Cache.detailCount or 0) > limit and head <= tail do
        local oldest = order[head]
        order[head] = nil
        head = head + 1
        if oldest and Cache.details[oldest.key] ~= nil
            and Cache.detailStamps[oldest.key] == oldest.stamp
        then
            Cache.details[oldest.key] = nil
            Cache.detailStamps[oldest.key] = nil
            Cache.detailCount = math.max(0, (Cache.detailCount or 1) - 1)
        end
    end

    -- Compact ring indices lazily if stale hit nodes grow past 4x limit.
    if (tail - head) > (limit * 4) then
        local compacted, n = {}, 0
        for idx = head, tail do
            local node = order[idx]
            if node and Cache.detailStamps[node.key] == node.stamp then
                n = n + 1
                compacted[n] = node
            end
        end
        Cache.detailOrder = compacted
        Cache.detailHead = 1
        Cache.detailTail = n
    else
        Cache.detailHead = head
    end
end

function Cache.ensureCurrent()
    local revision = currentPricingRevision()
    if Cache.pricingRevision ~= revision then
        Cache.clear()
    end
end

function Cache.clear()
    Cache.details = {}
    Cache.contexts = {}
    Cache.missing = {}
    Cache.detailOrder = {}
    Cache.detailHead = 1
    Cache.detailTail = 0
    Cache.detailStamps = {}
    Cache.detailClock = 0
    Cache.detailCount = 0
    Cache.built = false
    Cache.pricingRevision = currentPricingRevision()
end

function Cache.getDetails(fullType)
    Cache.ensureCurrent()
    local value = Cache.details[fullType]
    if value ~= nil then
        Cache.stats.detailHits = (Cache.stats.detailHits or 0) + 1
        touchDetail(fullType, false)
    else
        Cache.stats.detailMisses = (Cache.stats.detailMisses or 0) + 1
    end
    return value
end

function Cache.setDetails(fullType, details, skipClone)
    Cache.ensureCurrent()
    if type(fullType) ~= "string" or type(details) ~= "table" then
        return nil
    end

    local isNew = Cache.details[fullType] == nil
    touchDetail(fullType, isNew)
    local stored = skipClone == true and details or Core.deepCopy(details)
    Cache.details[fullType] = stored
    return stored
end

function Cache.recordEvaluation()
    Cache.ensureCurrent()
    Cache.stats.evaluations = (Cache.stats.evaluations or 0) + 1
end

function Cache.recordInstanceRequest()
    Cache.ensureCurrent()
    Cache.stats.instanceRequests = (Cache.stats.instanceRequests or 0) + 1
    Cache.stats.evaluations = (Cache.stats.evaluations or 0) + 1
end

function Cache.recordQueuedItem()
    Cache.ensureCurrent()
    Cache.stats.queuedItems = (Cache.stats.queuedItems or 0) + 1
end

function Cache.recordFailure()
    Cache.ensureCurrent()
    Cache.stats.failures = (Cache.stats.failures or 0) + 1
end

function Cache.getStats()
    Cache.ensureCurrent()
    local stats = Core.shallowCopy(Cache.stats or {})
    stats.contexts = 0
    stats.details = Cache.detailCount or 0
    stats.detailLimit = math.max(32, math.floor(tonumber(Cache.detailLimit) or 512))
    stats.pending = 0
    for _ in pairs(Cache.contexts or {}) do stats.contexts = stats.contexts + 1 end
    stats.pricingRevision = Cache.pricingRevision
    return stats
end

function Cache.getContext(fullType)
    return Cache.contexts[fullType]
end

function Cache.setContext(fullType, context)
    if type(fullType) ~= "string" or type(context) ~= "table" then
        return nil
    end
    Cache.contexts[fullType] = Core.deepCopy(context)
    return Cache.contexts[fullType]
end

return Cache
