-- MarketSense PolicySchema sanitizer and sparse-rule constructors.
local PC_Util = require "PsychopatzCore/Collections/PC_Util"

local Sanitize = {}

local function _sortAsc(a, b)
    return a < b
end

function Sanitize.trim(value)
    return (string.gsub(tostring(value or ""), "^%s*(.-)%s*$", "%1"))
end

local function clampInt(value, minimum, maximum)
    local num = tonumber(value)
    if num == nil or num ~= num or num == math.huge or num == -math.huge then
        return nil
    end
    num = math.floor(num + 0.5)
    if num < minimum then num = minimum end
    if num > maximum then num = maximum end
    return num
end

local function clampNum(value, minimum, maximum)
    local num = tonumber(value)
    if num == nil or num ~= num or num == math.huge or num == -math.huge then
        return nil
    end
    if num < minimum then num = minimum end
    if num > maximum then num = maximum end
    return num
end

local function sanitizeString(value, maxLen)
    if value == nil then return nil end
    local text = Sanitize.trim(value)
    if text == "" then return nil end
    if maxLen and #text > maxLen then
        text = string.sub(text, 1, maxLen)
    end
    return text
end

function Sanitize.isValidLuaPattern(pattern)
    if type(pattern) ~= "string" then return false, "pattern_not_string" end
    local text = Sanitize.trim(pattern)
    if text == "" or #text > 160 then return false, "pattern_length" end
    local ok, err = pcall(string.match, "Base.MarketSensePatternProbe", text)
    if not ok then
        return false, tostring(err or "invalid_pattern")
    end
    return true, text
end

function Sanitize.newEmpty(schemaId, schemaVersion, meta)
    meta = type(meta) == "table" and meta or {}
    return {
        schema = schemaId,
        schemaVersion = schemaVersion,
        meta = {
            name = sanitizeString(meta.name, 80) or "Default Economy",
            author = sanitizeString(meta.author, 64) or "",
            description = sanitizeString(meta.description, 240) or "",
            updatedAt = sanitizeString(meta.updatedAt, 48) or "",
        },
        global = {},
        categories = {},
        subcategories = {},
        tags = {},
        mods = {},
        items = {},
        rules = {
            blacklist = {},
            blacklistPatterns = {},
            whitelist = {},
            whitelistPatterns = {},
        },
    }
end

local function sanitizeModifierRule(raw, allowDisabled, allowStockPercent)
    if type(raw) ~= "table" then return nil end
    local out = {}
    local hasAny = false

    local pricePct = clampInt(raw.pricePercent, 0, 1000)
    if pricePct ~= nil and pricePct ~= 100 then
        out.pricePercent = pricePct
        hasAny = true
    end
    if allowStockPercent then
        local stockPct = clampInt(raw.stockPercent, 0, 1000)
        if stockPct ~= nil and stockPct ~= 100 then
            out.stockPercent = stockPct
            hasAny = true
        end
    end
    local addVal = clampInt(raw.add, -100000, 100000)
    if addVal ~= nil and addVal ~= 0 then
        out.add = addVal
        hasAny = true
    end
    local minPrice = clampInt(raw.minPrice, 1, 1000000)
    if minPrice ~= nil then
        out.minPrice = minPrice
        hasAny = true
    end
    if allowDisabled and raw.disabled == true then
        out.disabled = true
        hasAny = true
    end
    local reason = sanitizeString(raw.reason, 120)
    if reason ~= nil and hasAny then
        out.reason = reason
    end
    if not hasAny then return nil end
    return out
end

local function sanitizeTagList(raw)
    if type(raw) ~= "table" then return nil end
    local seen = {}
    local out = {}
    for i = 1, #raw do
        local tag = sanitizeString(raw[i], 96)
        if tag and not seen[tag] then
            seen[tag] = true
            out[#out + 1] = tag
        end
    end
    if #out == 0 then return nil end
    PC_Util.sort(out, _sortAsc)
    return out
end

local function sanitizeItemRule(raw)
    if type(raw) ~= "table" then return nil end
    local out = {}
    local hasAny = false

    local exact = clampInt(raw.price, 1, 10000000)
    if exact ~= nil then
        out.price = exact
        hasAny = true
    end
    local addVal = clampInt(raw.add, -100000, 100000)
    if addVal ~= nil and addVal ~= 0 then
        out.add = addVal
        hasAny = true
    end
    local multVal = clampNum(raw.mult, 0, 100)
    if multVal == nil and raw.pricePercent ~= nil then
        local pct = clampInt(raw.pricePercent, 0, 10000)
        if pct ~= nil and pct ~= 100 then
            multVal = pct / 100.0
        end
    end
    if multVal ~= nil and math.abs(multVal - 1.0) > 0.0001 then
        out.mult = math.floor((multVal * 1000) + 0.5) / 1000
        hasAny = true
    end
    local minPrice = clampInt(raw.minPrice, 1, 1000000)
    if minPrice ~= nil then
        out.minPrice = minPrice
        hasAny = true
    end
    local stockMin = clampInt(raw.stockMin or (type(raw.stock) == "table" and raw.stock.min), 0, 1000)
    local stockMax = clampInt(raw.stockMax or (type(raw.stock) == "table" and raw.stock.max), 0, 1000)
    if stockMin ~= nil then
        out.stockMin = stockMin
        hasAny = true
    end
    if stockMax ~= nil then
        out.stockMax = stockMax
        hasAny = true
    end
    if out.stockMin ~= nil and out.stockMax ~= nil and out.stockMin > out.stockMax then
        out.stockMin = out.stockMax
    end
    local addTags = sanitizeTagList(raw.addTags)
    if addTags then
        out.addTags = addTags
        hasAny = true
    end
    local removeTags = sanitizeTagList(raw.removeTags)
    if removeTags then
        out.removeTags = removeTags
        hasAny = true
    end
    local reason = sanitizeString(raw.reason, 120)
    if reason ~= nil and hasAny then
        out.reason = reason
    end
    if not hasAny then return nil end
    return out
end

local function sanitizeStringSetList(raw, maxLen)
    if type(raw) ~= "table" then return {} end
    local seen = {}
    local out = {}
    -- Accept both array form { "Base.Apple" } and map form { ["Base.Apple"] = true }
    for k, v in pairs(raw) do
        local candidate = nil
        if type(k) == "number" then
            candidate = sanitizeString(v, maxLen or 160)
        elseif v == true then
            candidate = sanitizeString(k, maxLen or 160)
        end
        if candidate and not seen[candidate] then
            seen[candidate] = true
            out[#out + 1] = candidate
        end
    end
    PC_Util.sort(out, _sortAsc)
    return out
end

local function sanitizePatternList(raw, warnings, label)
    local candidates = sanitizeStringSetList(raw, 160)
    local out = {}
    for i = 1, #candidates do
        local ok, result = Sanitize.isValidLuaPattern(candidates[i])
        if ok then
            out[#out + 1] = result
        elseif type(warnings) == "table" then
            warnings[#warnings + 1] = "skipped_invalid_" .. tostring(label) .. ":" .. tostring(candidates[i])
        end
    end
    return out
end

function Sanitize.sanitize(schemaId, schemaVersion, raw)
    local warnings = {}
    if type(raw) ~= "table" then
        return Sanitize.newEmpty(schemaId, schemaVersion), warnings
    end

    local policy = Sanitize.newEmpty(schemaId, schemaVersion, raw.meta)
    local g = type(raw.global) == "table" and raw.global or {}
    local preset = clampInt(g.economyPreset, 1, 4)
    if preset ~= nil and preset ~= 1 then policy.global.economyPreset = preset end
    local gp = clampInt(g.globalPricePercent, 10, 500)
    if gp ~= nil and gp ~= 100 then policy.global.globalPricePercent = gp end
    local gs = clampInt(g.globalStockPercent, 10, 500)
    if gs ~= nil and gs ~= 100 then policy.global.globalStockPercent = gs end
    local rp = clampInt(g.rareItemPremiumPercent, 0, 300)
    if rp ~= nil and rp ~= 100 then policy.global.rareItemPremiumPercent = rp end
    local cp = clampInt(g.usedConditionImpactPercent, 0, 200)
    if cp ~= nil and cp ~= 100 then policy.global.usedConditionImpactPercent = cp end
    local vp = clampInt(g.priceVariationPercent, 0, 30)
    if vp ~= nil and vp ~= 8 then policy.global.priceVariationPercent = vp end
    local vs = clampInt(g.priceVariationSeed, 1, 9999)
    if vs ~= nil and vs ~= 1 then policy.global.priceVariationSeed = vs end

    if type(raw.categories) == "table" then
        for key, rule in pairs(raw.categories) do
            local cleanKey = sanitizeString(key, 64)
            local cleanRule = cleanKey and sanitizeModifierRule(rule, false, true) or nil
            if cleanRule then policy.categories[cleanKey] = cleanRule end
        end
    end
    if type(raw.subcategories) == "table" then
        for key, rule in pairs(raw.subcategories) do
            local cleanKey = sanitizeString(key, 96)
            local cleanRule = cleanKey and sanitizeModifierRule(rule, false, true) or nil
            if cleanRule then policy.subcategories[cleanKey] = cleanRule end
        end
    end
    if type(raw.tags) == "table" then
        for key, rule in pairs(raw.tags) do
            local cleanKey = sanitizeString(key, 96)
            local cleanRule = cleanKey and sanitizeModifierRule(rule, false, false) or nil
            if cleanRule then policy.tags[cleanKey] = cleanRule end
        end
    end
    if type(raw.mods) == "table" then
        for key, rule in pairs(raw.mods) do
            local cleanKey = sanitizeString(key, 96)
            local cleanRule = cleanKey and sanitizeModifierRule(rule, true, true) or nil
            if cleanRule then policy.mods[cleanKey] = cleanRule end
        end
    end
    if type(raw.items) == "table" then
        for key, rule in pairs(raw.items) do
            local cleanKey = sanitizeString(key, 160)
            local cleanRule = cleanKey and sanitizeItemRule(rule) or nil
            if cleanRule then policy.items[cleanKey] = cleanRule end
        end
    end

    local rules = type(raw.rules) == "table" and raw.rules or {}
    policy.rules.blacklist = sanitizeStringSetList(rules.blacklist, 160)
    policy.rules.whitelist = sanitizeStringSetList(rules.whitelist, 160)
    policy.rules.blacklistPatterns = sanitizePatternList(rules.blacklistPatterns, warnings, "blacklist_pattern")
    policy.rules.whitelistPatterns = sanitizePatternList(rules.whitelistPatterns, warnings, "whitelist_pattern")

    return policy, warnings
end

return Sanitize
