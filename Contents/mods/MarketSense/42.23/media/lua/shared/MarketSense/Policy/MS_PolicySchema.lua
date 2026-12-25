-- Canonical MarketSense Economy Policy schema, sanitizer, sparse diff, and
-- MS1:<crc32>:<json> clipboard share-code codec.
-- Kahlua2-safe Lua 5.1: strict comparators, zero next(), zero dynamic code eval.

local PC_Util = require "PsychopatzCore/Collections/PC_Util"
local Json = require "PsychopatzCore/Serialization/PsychopatzJson"
local BinaryHash = require "PsychopatzCore/Storage/PsychopatzBinaryHash"

MarketSense = MarketSense or {}
MarketSense.PolicySchema = MarketSense.PolicySchema or {}

local Schema = MarketSense.PolicySchema

Schema.SCHEMA_ID = "MarketSense.Policy"
Schema.SCHEMA_VERSION = 1
Schema.SHARE_PREFIX = "MS1:"
Schema.MAX_SHARE_BYTES = 131072
Schema.JSON_LIMITS = {
    maxString = 131072,
    maxDepth = 16,
    maxCollection = 2048,
}

Schema.ROOT_CATEGORIES = {
    "Food", "Beverage", "Liquid", "Medical", "Weapon", "Tool",
    "Clothing", "Container", "Electronics", "Literature",
    "Resource", "Building", "Misc",
}

Schema.PRESET_PROFILES = {
    [1] = {
        id = 1,
        name = "Standard (Default)",
        shortName = "Standard",
        globalPricePercent = 100,
        globalStockPercent = 100,
        rareItemPremiumPercent = 100,
        usedConditionImpactPercent = 100,
        priceVariationPercent = 8,
    },
    [2] = {
        id = 2,
        name = "Abundant (Cheaper & More Stock)",
        shortName = "Abundant",
        globalPricePercent = 65,
        globalStockPercent = 140,
        rareItemPremiumPercent = 75,
        usedConditionImpactPercent = 80,
        priceVariationPercent = 8,
    },
    [3] = {
        id = 3,
        name = "Harsh (Expensive & Scarce)",
        shortName = "Harsh",
        globalPricePercent = 150,
        globalStockPercent = 65,
        rareItemPremiumPercent = 140,
        usedConditionImpactPercent = 120,
        priceVariationPercent = 10,
    },
    [4] = {
        id = 4,
        name = "Custom (Economy Studio)",
        shortName = "Custom",
        globalPricePercent = 100,
        globalStockPercent = 100,
        rareItemPremiumPercent = 100,
        usedConditionImpactPercent = 100,
        priceVariationPercent = 8,
    },
}

function Schema.GetPresetProfile(presetId)
    local id = tonumber(presetId) or 1
    return Schema.PRESET_PROFILES[id] or Schema.PRESET_PROFILES[1]
end

function Schema.MatchBuiltInPreset(globalTable)
    local g = type(globalTable) == "table" and globalTable or {}
    local gp = tonumber(g.globalPricePercent) or 100
    local gs = tonumber(g.globalStockPercent) or 100
    local rp = tonumber(g.rareItemPremiumPercent) or 100
    local cp = tonumber(g.usedConditionImpactPercent) or 100
    local vp = tonumber(g.priceVariationPercent) or 8
    for id = 1, 3 do
        local p = Schema.PRESET_PROFILES[id]
        if gp == p.globalPricePercent
            and gs == p.globalStockPercent
            and rp == p.rareItemPremiumPercent
            and cp == p.usedConditionImpactPercent
            and vp == p.priceVariationPercent
        then
            return id
        end
    end
    return 4
end

local function _sortAsc(a, b)
    return a < b
end

local function _sortDiffEntry(a, b)
    if a.section ~= b.section then return a.section < b.section end
    return tostring(a.key or "") < tostring(b.key or "")
end

local function trim(value)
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
    local text = trim(value)
    if text == "" then return nil end
    if maxLen and #text > maxLen then
        text = string.sub(text, 1, maxLen)
    end
    return text
end

function Schema.IsValidLuaPattern(pattern)
    if type(pattern) ~= "string" then return false, "pattern_not_string" end
    local text = trim(pattern)
    if text == "" or #text > 160 then return false, "pattern_length" end
    local ok, err = pcall(string.match, "Base.MarketSensePatternProbe", text)
    if not ok then
        return false, tostring(err or "invalid_pattern")
    end
    return true, text
end

function Schema.NewEmpty(meta)
    meta = type(meta) == "table" and meta or {}
    return {
        schema = Schema.SCHEMA_ID,
        schemaVersion = Schema.SCHEMA_VERSION,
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
        local ok, result = Schema.IsValidLuaPattern(candidates[i])
        if ok then
            out[#out + 1] = result
        elseif type(warnings) == "table" then
            warnings[#warnings + 1] = "skipped_invalid_" .. tostring(label) .. ":" .. tostring(candidates[i])
        end
    end
    return out
end

function Schema.Sanitize(raw)
    local warnings = {}
    if type(raw) ~= "table" then
        return Schema.NewEmpty(), warnings
    end

    local policy = Schema.NewEmpty(raw.meta)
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

function Schema.Clone(policy)
    local sanitized = Schema.Sanitize(policy)
    return sanitized
end

function Schema.IsEmpty(policy)
    if type(policy) ~= "table" then return true end
    for _ in pairs(policy.global or {}) do return false end
    for _ in pairs(policy.categories or {}) do return false end
    for _ in pairs(policy.subcategories or {}) do return false end
    for _ in pairs(policy.tags or {}) do return false end
    for _ in pairs(policy.mods or {}) do return false end
    for _ in pairs(policy.items or {}) do return false end
    local r = policy.rules or {}
    if #(r.blacklist or {}) > 0 or #(r.whitelist or {}) > 0
        or #(r.blacklistPatterns or {}) > 0 or #(r.whitelistPatterns or {}) > 0
    then
        return false
    end
    return true
end

function Schema.Fingerprint(policy)
    local clean = Schema.Sanitize(policy)
    local encoded = Json.Encode(clean, Schema.JSON_LIMITS)
    return string.format("%08x", BinaryHash.crc32(encoded or ""))
end

function Schema.EncodeShareCode(policy)
    local clean = Schema.Sanitize(policy)
    local jsonText, err = Json.Encode(clean, Schema.JSON_LIMITS)
    if not jsonText then
        return nil, err or "encode_failed"
    end
    if #jsonText > Schema.MAX_SHARE_BYTES then
        return nil, "share_code_too_large"
    end
    local crcHex = string.format("%08x", BinaryHash.crc32(jsonText))
    return Schema.SHARE_PREFIX .. crcHex .. ":" .. jsonText
end

function Schema.DecodeShareCode(rawCode)
    if type(rawCode) ~= "string" then
        return nil, "invalid_share_code"
    end
    local text = trim(rawCode)
    if #text == 0 then
        return nil, "empty_share_code"
    end
    if #text > (Schema.MAX_SHARE_BYTES + 32) then
        return nil, "share_code_too_large"
    end
    if string.sub(text, 1, #Schema.SHARE_PREFIX) ~= Schema.SHARE_PREFIX then
        return nil, "unsupported_share_prefix"
    end
    local body = string.sub(text, #Schema.SHARE_PREFIX + 1)
    local sep = string.find(body, ":", 1, true)
    if not sep or sep ~= 9 then
        return nil, "malformed_share_header"
    end
    local expectedHex = string.lower(string.sub(body, 1, 8))
    local jsonText = string.sub(body, 10)
    local actualHex = string.format("%08x", BinaryHash.crc32(jsonText))
    if expectedHex ~= actualHex then
        return nil, "checksum_mismatch"
    end
    local decoded, decodeErr = Json.Decode(jsonText, Schema.JSON_LIMITS)
    if type(decoded) ~= "table" then
        return nil, "json_decode_failed:" .. tostring(decodeErr or "unknown")
    end
    if decoded.schema ~= Schema.SCHEMA_ID then
        return nil, "wrong_policy_schema"
    end
    if tonumber(decoded.schemaVersion) ~= Schema.SCHEMA_VERSION then
        return nil, "unsupported_schema_version"
    end
    local clean, warnings = Schema.Sanitize(decoded)
    return clean, nil, warnings
end

local function formatModifierSummary(rule)
    local parts = {}
    if rule.disabled == true then parts[#parts + 1] = "DISABLED" end
    if rule.price ~= nil then parts[#parts + 1] = "Exact $" .. tostring(rule.price) end
    if rule.pricePercent ~= nil then parts[#parts + 1] = "Price " .. tostring(rule.pricePercent) .. "%" end
    if rule.mult ~= nil then
        parts[#parts + 1] = "Price " .. tostring(math.floor((rule.mult * 100) + 0.5)) .. "%"
    end
    if rule.add ~= nil and rule.add ~= 0 then
        parts[#parts + 1] = (rule.add > 0 and "+$" or "-$") .. tostring(math.abs(rule.add))
    end
    if rule.minPrice ~= nil then parts[#parts + 1] = "Min $" .. tostring(rule.minPrice) end
    if rule.stockPercent ~= nil then parts[#parts + 1] = "Stock " .. tostring(rule.stockPercent) .. "%" end
    if rule.stockMin ~= nil or rule.stockMax ~= nil then
        parts[#parts + 1] = "Stock " .. tostring(rule.stockMin or "?") .. "-" .. tostring(rule.stockMax or "?")
    end
    if type(rule.addTags) == "table" and #rule.addTags > 0 then
        parts[#parts + 1] = "+Tags(" .. tostring(#rule.addTags) .. ")"
    end
    if type(rule.removeTags) == "table" and #rule.removeTags > 0 then
        parts[#parts + 1] = "-Tags(" .. tostring(#rule.removeTags) .. ")"
    end
    return table.concat(parts, " | ")
end

local GLOBAL_LABELS = {
    economyPreset              = { title = "Economy Preset",              unit = "preset", default = 1 },
    globalPricePercent         = { title = "Global Item Prices",          unit = "%",      default = 100 },
    globalStockPercent         = { title = "Global Trader Stock",         unit = "%",      default = 100 },
    rareItemPremiumPercent     = { title = "Rare & Luxury Premium",       unit = "%",      default = 100 },
    usedConditionImpactPercent = { title = "Used & Damaged Value Impact", unit = "%",      default = 100 },
    priceVariationPercent      = { title = "Per-Save Price Variation",    unit = "%",      default = 8 },
    priceVariationSeed         = { title = "Price Variation Seed",        unit = "",       default = 1 },
}

local function formatGlobalDiff(key, value)
    local spec = GLOBAL_LABELS[key]
    if key == "economyPreset" then
        local profile = Schema.GetPresetProfile(value)
        return profile.name .. string.format(
            "  (Prices %d%%, Stock %d%%, Rare %d%%, Wear %d%%)",
            profile.globalPricePercent,
            profile.globalStockPercent,
            profile.rareItemPremiumPercent,
            profile.usedConditionImpactPercent
        )
    end
    if not spec then return tostring(value) end
    if spec.unit == "%" then
        return tostring(value) .. "%  (default " .. tostring(spec.default) .. "%)"
    end
    return tostring(value) .. "  (default " .. tostring(spec.default) .. ")"
end

local function friendlyItemTitle(fullType)
    if type(getItemNameFromFullType) == "function" then
        local ok, name = pcall(getItemNameFromFullType, fullType)
        if ok and type(name) == "string" and name ~= "" and name ~= fullType then
            return name .. " (" .. tostring(fullType) .. ")"
        end
    end
    return tostring(fullType)
end

function Schema.DiffSummary(policy, catalogItems, activeModSet)
    local clean = Schema.Sanitize(policy)
    local rows = {}
    local counts = {
        global = 0, categories = 0, subcategories = 0, tags = 0,
        mods = 0, items = 0, blacklist = 0, whitelist = 0, dormant = 0,
    }

    for k, v in pairs(clean.global) do
        local spec = GLOBAL_LABELS[k]
        counts.global = counts.global + 1
        rows[#rows + 1] = {
            section = "global",
            sectionLabel = "Global",
            key = k,
            displayTitle = spec and spec.title or tostring(k),
            summary = formatGlobalDiff(k, v),
            dormant = false,
        }
    end
    for k, rule in pairs(clean.categories) do
        counts.categories = counts.categories + 1
        rows[#rows + 1] = {
            section = "categories",
            sectionLabel = "Category",
            key = k,
            displayTitle = "Category: " .. tostring(k),
            summary = formatModifierSummary(rule),
            dormant = false,
        }
    end
    for k, rule in pairs(clean.subcategories) do
        counts.subcategories = counts.subcategories + 1
        local pretty = string.gsub(tostring(k), "%.", " -> ", 1)
        rows[#rows + 1] = {
            section = "subcategories",
            sectionLabel = "Subcategory",
            key = k,
            displayTitle = "Subcategory: " .. pretty,
            summary = formatModifierSummary(rule),
            dormant = false,
        }
    end
    for k, rule in pairs(clean.tags) do
        counts.tags = counts.tags + 1
        rows[#rows + 1] = {
            section = "tags",
            sectionLabel = "Tag / Rarity",
            key = k,
            displayTitle = "Tag: " .. tostring(k),
            summary = formatModifierSummary(rule),
            dormant = false,
        }
    end
    for k, rule in pairs(clean.mods) do
        counts.mods = counts.mods + 1
        local isDormant = type(activeModSet) == "table"
            and k ~= "Vanilla" and k ~= "Base"
            and activeModSet[k] ~= true
        if isDormant then counts.dormant = counts.dormant + 1 end
        rows[#rows + 1] = {
            section = "mods",
            sectionLabel = "Mod",
            key = k,
            displayTitle = "Mod: " .. tostring(k),
            summary = formatModifierSummary(rule),
            dormant = isDormant,
        }
    end
    for k, rule in pairs(clean.items) do
        counts.items = counts.items + 1
        local isDormant = type(catalogItems) == "table" and catalogItems[k] == nil
        if isDormant then counts.dormant = counts.dormant + 1 end
        rows[#rows + 1] = {
            section = "items",
            sectionLabel = "Item Override",
            key = k,
            displayTitle = "Item: " .. friendlyItemTitle(k),
            summary = formatModifierSummary(rule),
            dormant = isDormant,
        }
    end
    for _, fullType in ipairs(clean.rules.blacklist) do
        counts.blacklist = counts.blacklist + 1
        local isDormant = type(catalogItems) == "table" and catalogItems[fullType] == nil
        if isDormant then counts.dormant = counts.dormant + 1 end
        rows[#rows + 1] = {
            section = "blacklist",
            sectionLabel = "Blacklist",
            key = fullType,
            displayTitle = "Blacklisted: " .. friendlyItemTitle(fullType),
            summary = "Hidden from traders and market catalog",
            dormant = isDormant,
        }
    end
    for _, pat in ipairs(clean.rules.blacklistPatterns) do
        counts.blacklist = counts.blacklist + 1
        rows[#rows + 1] = {
            section = "blacklistPatterns",
            sectionLabel = "Blacklist Pattern",
            key = pat,
            displayTitle = "Blacklist Pattern: " .. tostring(pat),
            summary = "Hides every matching item ID from market",
            dormant = false,
        }
    end
    for _, fullType in ipairs(clean.rules.whitelist) do
        counts.whitelist = counts.whitelist + 1
        local isDormant = type(catalogItems) == "table" and catalogItems[fullType] == nil
        if isDormant then counts.dormant = counts.dormant + 1 end
        rows[#rows + 1] = {
            section = "whitelist",
            sectionLabel = "Whitelist",
            key = fullType,
            displayTitle = "Whitelisted: " .. friendlyItemTitle(fullType),
            summary = "Force-allowed (overrides blacklist rules)",
            dormant = isDormant,
        }
    end
    for _, pat in ipairs(clean.rules.whitelistPatterns) do
        counts.whitelist = counts.whitelist + 1
        rows[#rows + 1] = {
            section = "whitelistPatterns",
            sectionLabel = "Whitelist Pattern",
            key = pat,
            displayTitle = "Whitelist Pattern: " .. tostring(pat),
            summary = "Force-allows matching item IDs",
            dormant = false,
        }
    end

    PC_Util.sort(rows, _sortDiffEntry)
    return rows, counts
end

return Schema
