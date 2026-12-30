local PC_Util = require "PsychopatzCore/Collections/PC_Util"
local Shared = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_Shared"

local Query = {}
local Registry = Shared.Registry
local Core = Shared.Core

Query.MAX_RESULTS = 256

local function registryRevision()
    local config = MarketSense and MarketSense.Config or nil
    return math.max(0, math.floor(tonumber(
        config and config.ItemRegistryRevision
    ) or 0))
end

local function availabilityStatus(value)
    if type(value) ~= "table" then return nil end
    return tostring(value.status or "")
end

local function obtainable(value)
    if type(value) ~= "table" then return false end
    if value.obtainable ~= nil then return value.obtainable == true end
    local status = availabilityStatus(value)
    return status == "obtainable" or status == "cached"
end

local function resetIndex()
    Registry.state.queryIndex = {
        revision = registryRevision(),
        all = {},
        byCategory = {},
        bySubcategory = {},
        byTag = {},
        byOrigin = {},
        byTradeClass = {},
        obtainable = {},
        obtainableByCategory = {},
        obtainableBySubcategory = {},
        obtainableByTag = {},
        obtainableByOrigin = {},
        obtainableByTradeClass = {},
        modded = {},
        obtainableModded = {},
        moddedByCategory = {},
        obtainableModdedByCategory = {},
        obtainableModdedBySubcategory = {},
    }
    return Registry.state.queryIndex
end

local function add(list, value)
    list[#list + 1] = value
end

local function subcategoryKey(entry)
    local category = tostring(entry.category or "")
    local subcategory = tostring(entry.subcategory or "")
    if category == "" or subcategory == "" then return nil end
    if string.find(subcategory, ".", 1, true) then
        return subcategory
    end
    return category .. "." .. subcategory
end

local function hashSeed(raw)
    if type(raw) == "number" then
        local v = math.floor(math.abs(raw)) % 2147483647
        return v > 0 and v or 1
    end
    local text = tostring(raw or "marketsense")
    local h = 5381
    for i = 1, #text do
        h = (h * 33 + string.byte(text, i)) % 2147483647
    end
    return h > 0 and h or 1
end

local function gcd(a, b)
    while b ~= 0 do
        local t = a % b
        a = b
        b = t
    end
    return a
end

local function coprimeStep(n, seed)
    if n <= 1 then return 1 end
    local golden = math.floor(n * 0.61803398875)
    local step = ((golden + (seed % n)) % n)
    if step <= 0 then step = 1 end
    if gcd(step, n) == 1 then return step end
    for delta = 1, n do
        local cand = ((step + delta - 1) % n) + 1
        if gcd(cand, n) == 1 then return cand end
    end
    return 1
end

local function indexTagList(targetMap, seen, list, fullType)
    if type(list) ~= "table" then return end
    for i = 1, #list do
        local tag = list[i]
        if type(tag) == "string" and tag ~= "" and not seen[tag] then
            seen[tag] = true
            local bucket = targetMap[tag]
            if not bucket then
                bucket = {}
                targetMap[tag] = bucket
            end
            bucket[#bucket + 1] = fullType
        end
    end
end

local function entryHasTag(entry, wantTag)
    if type(wantTag) ~= "string" or wantTag == "" then return true end
    local expanded = entry.expandedTags
    if type(expanded) == "table" then
        for i = 1, #expanded do
            if expanded[i] == wantTag then return true end
        end
    end
    local tags = entry.tags
    if type(tags) == "table" then
        for i = 1, #tags do
            if tags[i] == wantTag then return true end
        end
    end
    return false
end

local TIER_TAGS = { "Tier.1", "Tier.2", "Tier.3", "Tier.4", "Tier.5" }

local function normalizeFilterValue(raw)
    if type(raw) == "table" then
        if #raw > 0 then return raw end
        for k, v in pairs(raw) do
            if v == true and type(k) == "string" and k ~= "" then
                return raw
            end
        end
        return nil
    end
    if raw == nil then return nil end
    local text = tostring(raw)
    return text ~= "" and text or nil
end

local function entryMatchesSingleAxis(entry, prefix, token)
    if type(token) ~= "string" or token == "" then return false end
    if string.find(token, ".", 1, true) then
        return entryHasTag(entry, token)
    end
    return entryHasTag(entry, prefix .. token)
end

local function entryMatchesAxis(entry, prefix, wantValue)
    if wantValue == nil then return true end
    if type(wantValue) == "string" then
        if wantValue == "" then return true end
        return entryMatchesSingleAxis(entry, prefix, wantValue)
    end
    if type(wantValue) == "table" then
        local any = false
        if #wantValue > 0 then
            for i = 1, #wantValue do
                local token = tostring(wantValue[i] or "")
                if token ~= "" then
                    any = true
                    if entryMatchesSingleAxis(entry, prefix, token) then
                        return true
                    end
                end
            end
            return not any
        end
        for k, v in pairs(wantValue) do
            if v == true and type(k) == "string" and k ~= "" then
                any = true
                if entryMatchesSingleAxis(entry, prefix, k) then
                    return true
                end
            end
        end
        return not any
    end
    return true
end

local function entryMatchesSingleRarity(entry, token)
    if type(token) ~= "string" or token == "" then return false end
    if tostring(entry.rarity or "") == token then return true end
    return entryMatchesSingleAxis(entry, "Rarity.", token)
end

local function entryMatchesRarity(entry, wantRarity)
    if wantRarity == nil then return true end
    if type(wantRarity) == "string" then
        if wantRarity == "" then return true end
        return entryMatchesSingleRarity(entry, wantRarity)
    end
    if type(wantRarity) == "table" then
        local any = false
        if #wantRarity > 0 then
            for i = 1, #wantRarity do
                local token = tostring(wantRarity[i] or "")
                if token ~= "" then
                    any = true
                    if entryMatchesSingleRarity(entry, token) then
                        return true
                    end
                end
            end
            return not any
        end
        for k, v in pairs(wantRarity) do
            if v == true and type(k) == "string" and k ~= "" then
                any = true
                if entryMatchesSingleRarity(entry, k) then
                    return true
                end
            end
        end
        return not any
    end
    return true
end

local function entryMatchesOrigin(entry, wantOrigin)
    if wantOrigin == nil then return true end
    local entryOrigin = string.lower(tostring(entry.origin or entry.sourceModId or "Vanilla"))
    if type(wantOrigin) == "string" then
        if wantOrigin == "" then return true end
        return entryOrigin == string.lower(wantOrigin)
    end
    if type(wantOrigin) == "table" then
        local any = false
        if #wantOrigin > 0 then
            for i = 1, #wantOrigin do
                local token = tostring(wantOrigin[i] or "")
                if token ~= "" then
                    any = true
                    if entryOrigin == string.lower(token) then
                        return true
                    end
                end
            end
            return not any
        end
        for k, v in pairs(wantOrigin) do
            if v == true and type(k) == "string" and k ~= "" then
                any = true
                if entryOrigin == string.lower(k) then
                    return true
                end
            end
        end
        return not any
    end
    return true
end

local function entryTierNumber(entry)
    for t = 5, 1, -1 do
        if entryHasTag(entry, TIER_TAGS[t]) then
            return t
        end
    end
    return 1
end

local function entryHasAnyExcludedTag(entry, excludeTags)
    if type(excludeTags) ~= "table" then return false end
    if #excludeTags > 0 then
        for i = 1, #excludeTags do
            if entryHasTag(entry, tostring(excludeTags[i])) then
                return true
            end
        end
        return false
    end
    for k, v in pairs(excludeTags) do
        if v == true and type(k) == "string" and entryHasTag(entry, k) then
            return true
        end
    end
    return false
end

local function buildIndex()
    local revision = registryRevision()
    local state = Registry.state
    local existing = state.queryIndex
    if type(existing) == "table"
        and existing.revision == revision
    then
        return existing
    end

    local index = resetIndex()
    local catalog = state.catalog
    if type(catalog) ~= "table"
        or type(catalog.items) ~= "table"
    then
        return index
    end

    local tagSeen = {}
    for fullType, entry in pairs(catalog.items) do
        if type(fullType) == "string" and fullType ~= ""
            and type(entry) == "table"
            and entry.policyBlocked ~= true
        then
            add(index.all, fullType)
            local category = tostring(entry.category or "")
            local subKey = subcategoryKey(entry)
            if category ~= "" then
                index.byCategory[category] =
                    index.byCategory[category] or {}
                add(index.byCategory[category], fullType)
            end
            if subKey then
                index.bySubcategory[subKey] =
                    index.bySubcategory[subKey] or {}
                add(index.bySubcategory[subKey], fullType)
            end
            for k in pairs(tagSeen) do tagSeen[k] = nil end
            indexTagList(index.byTag, tagSeen, entry.expandedTags, fullType)
            indexTagList(index.byTag, tagSeen, entry.tags, fullType)

            local originId = tostring(entry.origin or entry.sourceModId or "Vanilla")
            if originId == "" then originId = "Vanilla" end
            index.byOrigin[originId] = index.byOrigin[originId] or {}
            add(index.byOrigin[originId], fullType)

            for tIdx = 1, #(entry.tags or {}) do
                local t = tostring(entry.tags[tIdx] or "")
                if string.sub(t, 1, 6) == "Trade." then
                    local tradeKey = string.sub(t, 7)
                    index.byTradeClass[tradeKey] = index.byTradeClass[tradeKey] or {}
                    add(index.byTradeClass[tradeKey], fullType)
                end
            end

            local isModded = tostring(entry.sourceModId or "")
                ~= "Vanilla"
                and tostring(entry.sourceModId or "") ~= ""
            if isModded then
                add(index.modded, fullType)
                if category ~= "" then
                    index.moddedByCategory[category] =
                        index.moddedByCategory[category] or {}
                    add(index.moddedByCategory[category], fullType)
                end
            end
            if obtainable(entry.availability) then
                add(index.obtainable, fullType)
                for k in pairs(tagSeen) do tagSeen[k] = nil end
                indexTagList(index.obtainableByTag, tagSeen, entry.expandedTags, fullType)
                indexTagList(index.obtainableByTag, tagSeen, entry.tags, fullType)
                index.obtainableByOrigin[originId] = index.obtainableByOrigin[originId] or {}
                add(index.obtainableByOrigin[originId], fullType)
                for tIdx = 1, #(entry.tags or {}) do
                    local t = tostring(entry.tags[tIdx] or "")
                    if string.sub(t, 1, 6) == "Trade." then
                        local tradeKey = string.sub(t, 7)
                        index.obtainableByTradeClass[tradeKey] = index.obtainableByTradeClass[tradeKey] or {}
                        add(index.obtainableByTradeClass[tradeKey], fullType)
                    end
                end
                if isModded then
                    add(index.obtainableModded, fullType)
                    if category ~= "" then
                        index.obtainableModdedByCategory[category] =
                            index.obtainableModdedByCategory[category] or {}
                        add(index.obtainableModdedByCategory[category], fullType)
                    end
                    if subKey then
                        index.obtainableModdedBySubcategory[subKey] =
                            index.obtainableModdedBySubcategory[subKey] or {}
                        add(index.obtainableModdedBySubcategory[subKey], fullType)
                    end
                end
                if category ~= "" then
                    index.obtainableByCategory[category] =
                        index.obtainableByCategory[category] or {}
                    add(index.obtainableByCategory[category], fullType)
                end
                if subKey then
                    index.obtainableBySubcategory[subKey] =
                        index.obtainableBySubcategory[subKey] or {}
                    add(index.obtainableBySubcategory[subKey], fullType)
                end
            end
        end
    end

    PC_Util.sort(index.all)
    PC_Util.sort(index.obtainable)
    PC_Util.sort(index.modded)
    PC_Util.sort(index.obtainableModded)
    for _, rows in pairs(index.byCategory) do PC_Util.sort(rows) end
    for _, rows in pairs(index.bySubcategory) do PC_Util.sort(rows) end
    for _, rows in pairs(index.byTag) do PC_Util.sort(rows) end
    for _, rows in pairs(index.byOrigin) do PC_Util.sort(rows) end
    for _, rows in pairs(index.byTradeClass) do PC_Util.sort(rows) end
    for _, rows in pairs(index.obtainableByCategory) do
        PC_Util.sort(rows)
    end
    for _, rows in pairs(index.obtainableBySubcategory) do
        PC_Util.sort(rows)
    end
    for _, rows in pairs(index.obtainableByTag) do
        PC_Util.sort(rows)
    end
    for _, rows in pairs(index.obtainableByOrigin) do
        PC_Util.sort(rows)
    end
    for _, rows in pairs(index.obtainableByTradeClass) do
        PC_Util.sort(rows)
    end
    for _, rows in pairs(index.moddedByCategory) do
        PC_Util.sort(rows)
    end
    for _, rows in pairs(index.obtainableModdedByCategory) do
        PC_Util.sort(rows)
    end
    for _, rows in pairs(index.obtainableModdedBySubcategory) do
        PC_Util.sort(rows)
    end
    return index
end

local function descriptor(entry, includeTags)
    local stock = nil
    if type(entry.stock) == "table" then
        stock = {
            min = tonumber(entry.stock.min) or 0,
            max = tonumber(entry.stock.max) or 0,
        }
    end
    local result = {
        fullType = entry.fullType,
        moduleName = entry.moduleName,
        typeName = entry.typeName,
        sourceModId = entry.sourceModId,
        category = entry.category,
        subcategory = entry.subcategory,
        primary = entry.primary,
        price = tonumber(entry.price),
        stock = stock,
        availability = type(entry.availability) == "table"
            and {
                status = entry.availability.status,
                obtainable = obtainable(entry.availability),
            }
            or nil,
    }
    if includeTags == true then
        result.tags = Core.deepCopy(entry.tags or {})
        result.expandedTags = Core.deepCopy(entry.expandedTags or {})
    end
    return result
end

function Query.isReady()
    local state = Registry.state
    if not (state and state.loaded == true and type(state.catalog) == "table") then
        if type(Registry.ensureLoaded) == "function" then
            Registry.ensureLoaded(false)
        end
        state = Registry.state or {}
    end
    return state.loaded == true
        and state.stale ~= true
        and type(state.catalog) == "table"
        and type(state.catalog.items) == "table"
end

function Query.getRevision()
    return registryRevision()
end

function Query.get(fullType, options)
    if type(fullType) ~= "string" or fullType == "" then
        return nil, "item_required"
    end
    if not Query.isReady() then
        return nil, "catalog_not_ready"
    end
    local catalog = Registry.state.catalog
    local entry = catalog.items[fullType]
    if type(entry) ~= "table" then return nil, "item_not_found" end
    if entry.policyBlocked == true then return nil, "item_blacklisted" end
    options = type(options) == "table" and options or {}
    return descriptor(entry, options.includeTags == true)
end

function Query.query(options)
    options = type(options) == "table" and options or {}
    if not Query.isReady() then
        return {}, "catalog_not_ready"
    end

    local limit = math.max(1, math.min(
        Query.MAX_RESULTS,
        math.floor(tonumber(options.limit) or 32)
    ))
    local offset = math.max(
        0,
        math.floor(tonumber(options.offset) or 0)
    )
    local category = options.category
        and tostring(options.category) or nil
    if category == "" then category = nil end
    local obtainableOnly = options.obtainableOnly == true
    local moddedOnly = options.moddedOnly == true

    local index = buildIndex()
    local rows
    if category and moddedOnly and obtainableOnly then
        rows = index.obtainableModdedByCategory[category] or {}
    elseif category and moddedOnly then
        rows = index.moddedByCategory[category] or {}
    elseif moddedOnly and obtainableOnly then
        rows = index.obtainableModded
    elseif moddedOnly then
        rows = index.modded
    elseif category and obtainableOnly then
        rows = index.obtainableByCategory[category] or {}
    elseif category then
        rows = index.byCategory[category] or {}
    elseif obtainableOnly then
        rows = index.obtainable
    else
        rows = index.all
    end

    local catalog = Registry.state.catalog
    local output = {}
    local startIndex = offset + 1
    local endIndex = math.min(#rows, offset + limit)
    for indexValue = startIndex, endIndex do
        local fullType = rows[indexValue]
        local entry = catalog.items[fullType]
        if type(entry) == "table" then
            output[#output + 1] =
                descriptor(entry, options.includeTags == true)
        end
    end

    return output, nil, {
        revision = index.revision,
        total = #rows,
        offset = offset,
        limit = limit,
        nextOffset = endIndex < #rows and endIndex or nil,
    }
end

function Query.sample(options)
    options = type(options) == "table" and options or {}
    if not Query.isReady() then
        return {}, "catalog_not_ready"
    end

    local limit = math.max(1, math.min(
        Query.MAX_RESULTS,
        math.floor(tonumber(options.limit) or 16)
    ))
    local category = options.category and tostring(options.category) or nil
    if category == "" then category = nil end
    local subcategory = options.subcategory and tostring(options.subcategory) or nil
    if subcategory == "" then
        subcategory = nil
    elseif subcategory and category and not string.find(subcategory, ".", 1, true) then
        subcategory = category .. "." .. subcategory
    end
    local tag = options.tag and tostring(options.tag) or nil
    if tag == "" then tag = nil end
    local rarity = normalizeFilterValue(options.rarity)
    local origin = normalizeFilterValue(options.origin)
    local craft = normalizeFilterValue(options.craft)
    local trade = normalizeFilterValue(options.trade)
    local tier = normalizeFilterValue(options.tier)
    local minTier = tonumber(options.minTier)
    local maxTier = tonumber(options.maxTier)
    local role = normalizeFilterValue(options.role)
    local theme = normalizeFilterValue(options.theme)
    local excludeTags = type(options.excludeTags) == "table" and options.excludeTags or nil

    local obtainableOnly = options.obtainableOnly == nil and true or (options.obtainableOnly == true)
    local moddedOnly = options.moddedOnly == true
    local vanillaOnly = options.vanillaOnly == true
    local minPrice = tonumber(options.minPrice)
    local maxPrice = tonumber(options.maxPrice)
    local seed = hashSeed(options.seed)

    local index = buildIndex()
    local rows
    local needCategoryCheck = false
    local needSubcategoryCheck = false
    local needTagCheck = false
    local needObtainableCheck = false
    local needModdedCheck = false

    if subcategory then
        if moddedOnly and obtainableOnly then
            rows = index.obtainableModdedBySubcategory[subcategory] or {}
        elseif obtainableOnly then
            rows = index.obtainableBySubcategory[subcategory] or {}
            needModdedCheck = moddedOnly
        else
            rows = index.bySubcategory[subcategory] or {}
            needModdedCheck = moddedOnly
        end
        needTagCheck = tag ~= nil
    elseif tag then
        if obtainableOnly then
            rows = index.obtainableByTag[tag] or {}
        else
            rows = index.byTag[tag] or {}
        end
        needCategoryCheck = category ~= nil
        needModdedCheck = moddedOnly
    elseif category then
        if moddedOnly and obtainableOnly then
            rows = index.obtainableModdedByCategory[category] or {}
        elseif moddedOnly then
            rows = index.moddedByCategory[category] or {}
        elseif obtainableOnly then
            rows = index.obtainableByCategory[category] or {}
        else
            rows = index.byCategory[category] or {}
        end
    elseif moddedOnly and obtainableOnly then
        rows = index.obtainableModded
    elseif moddedOnly then
        rows = index.modded
    elseif obtainableOnly then
        rows = index.obtainable
    else
        rows = index.all
    end

    local total = #rows
    if total == 0 then
        return {}, nil, {
            revision = index.revision,
            total = 0,
            sampled = 0,
            limit = limit,
            seed = seed,
            probes = 0,
        }
    end

    local hasPostFilter = needCategoryCheck or needSubcategoryCheck or needTagCheck
        or needObtainableCheck or needModdedCheck or vanillaOnly
        or rarity ~= nil or origin ~= nil or craft ~= nil or trade ~= nil
        or tier ~= nil or minTier ~= nil or maxTier ~= nil
        or role ~= nil or theme ~= nil or excludeTags ~= nil
        or minPrice ~= nil or maxPrice ~= nil

    local catalog = Registry.state.catalog
    local output = {}
    local startIdx = (seed % total) + 1
    local step = coprimeStep(total, seed)
    local cursor = startIdx
    local probes = 0
    local includeTags = options.includeTags == true

    while probes < total and #output < limit do
        probes = probes + 1
        local fullType = rows[cursor]
        local entry = catalog.items[fullType]
        if type(entry) == "table" then
            local ok = true
            if hasPostFilter then
                if needCategoryCheck and tostring(entry.category or "") ~= category then
                    ok = false
                elseif needModdedCheck then
                    local srcMod = tostring(entry.sourceModId or "")
                    if srcMod == "" or srcMod == "Vanilla" then ok = false end
                end
                if ok and vanillaOnly then
                    local srcMod = tostring(entry.sourceModId or "")
                    if srcMod ~= "" and srcMod ~= "Vanilla" then ok = false end
                end
                if ok and needTagCheck and not entryHasTag(entry, tag) then
                    ok = false
                end
                if ok and rarity ~= nil and not entryMatchesRarity(entry, rarity) then
                    ok = false
                end
                if ok and origin ~= nil and not entryMatchesOrigin(entry, origin) then
                    ok = false
                end
                if ok and craft ~= nil and not entryMatchesAxis(entry, "Craft.", craft) then
                    ok = false
                end
                if ok and trade ~= nil and not entryMatchesAxis(entry, "Trade.", trade) then
                    ok = false
                end
                if ok and tier ~= nil and not entryMatchesAxis(entry, "Tier.", tier) then
                    ok = false
                end
                if ok and (minTier ~= nil or maxTier ~= nil) then
                    local entryTier = entryTierNumber(entry)
                    if minTier ~= nil and entryTier < minTier then
                        ok = false
                    elseif maxTier ~= nil and entryTier > maxTier then
                        ok = false
                    end
                end
                if ok and role ~= nil and not entryMatchesAxis(entry, "Role.", role) then
                    ok = false
                end
                if ok and theme ~= nil and not entryMatchesAxis(entry, "Theme.", theme) then
                    ok = false
                end
                if ok and excludeTags ~= nil and entryHasAnyExcludedTag(entry, excludeTags) then
                    ok = false
                end
                if ok and (minPrice ~= nil or maxPrice ~= nil) then
                    local price = tonumber(entry.price)
                    if price == nil then
                        ok = false
                    elseif minPrice ~= nil and price < minPrice then
                        ok = false
                    elseif maxPrice ~= nil and price > maxPrice then
                        ok = false
                    end
                end
            end
            if ok then
                output[#output + 1] = descriptor(entry, includeTags)
            end
        end
        cursor = ((cursor - 1 + step) % total) + 1
    end

    return output, nil, {
        revision = index.revision,
        total = total,
        sampled = #output,
        limit = limit,
        seed = seed,
        probes = probes,
    }
end

function Query.invalidate()
    Registry.state.queryIndex = nil
end

return Query
