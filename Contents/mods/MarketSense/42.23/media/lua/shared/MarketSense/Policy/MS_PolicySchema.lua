-- Canonical MarketSense Economy Policy schema facade and MS1 share-code codec.
-- Kahlua2-safe Lua 5.1: strict comparators, zero next(), zero dynamic code eval.
local Json = require "PsychopatzCore/Serialization/PsychopatzJson"
local BinaryHash = require "PsychopatzCore/Storage/PsychopatzBinaryHash"
local Sanitize = require "MarketSense/Policy/MS_PolicySchema_Sanitize"
local Diff = require "MarketSense/Policy/MS_PolicySchema_Diff"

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

Schema.IsValidLuaPattern = Sanitize.isValidLuaPattern

function Schema.NewEmpty(meta)
    return Sanitize.newEmpty(Schema.SCHEMA_ID, Schema.SCHEMA_VERSION, meta)
end

function Schema.Sanitize(raw)
    return Sanitize.sanitize(Schema.SCHEMA_ID, Schema.SCHEMA_VERSION, raw)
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
    local text = Sanitize.trim(rawCode)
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

function Schema.DiffSummary(policy, catalogItems, activeModSet)
    local clean = Schema.Sanitize(policy)
    return Diff.buildSummary(clean, catalogItems, activeModSet, Schema.GetPresetProfile)
end

return Schema
