-- Pure matching, evidence, threshold, and context helpers for Theme filter.
require "MarketSense/MS_Config"
require "MarketSense/MS_TagEvidence"
local Rules = require "MarketSense/signatures/TagFilters/MS_filter_Theme_Rules"

local Config = MarketSense.ItemRuntimeConfig
local TagEvidence = MarketSense.TagEvidence
local H = {}

local function isLetter(value)
    return value ~= "" and string.match(value, "^[a-z]$") ~= nil
end

function H.matchTerm(text, term)
    text = string.lower(tostring(text or ""))
    term = string.lower(tostring(term or ""))
    if text == "" or term == "" then return nil end

    local start = string.find(text, term, 1, true)
    while start do
        local before = string.sub(text, start - 1, start - 1)
        local after = string.sub(text, start + #term, start + #term)
        local beforeBoundary = start == 1 or not isLetter(before)
        local afterBoundary = after == "" or not isLetter(after)

        -- `camo` accepts CamoPants but rejects Guacamole; short terms (<= 4 chars)
        -- require both word boundaries to avoid gin/ginger, saw/sawfly, jack/jacket.
        if term == "camo" then
            if beforeBoundary then return start end
        elseif #term <= 4 then
            if beforeBoundary and afterBoundary then return start end
        elseif beforeBoundary or #term >= 6 then
            return start
        end
        start = string.find(text, term, start + 1, true)
    end
    return nil
end

function H.findTerm(ctx, terms, fields)
    local tok = type(ctx and ctx.tokens) == "table" and ctx.tokens or nil
    for _, field in ipairs(fields or Rules.TEXT_FIELDS) do
        local value = ctx and ctx[field.key]
        local text = tostring(value or "")
        for _, term in ipairs(terms or {}) do
            if tok and #term <= 4 and (field.key == "idLower" or field.key == "displayNameLower") then
                if tok[term] == true then
                    return field.name, term
                end
            elseif H.matchTerm(text, term) then
                return field.name, term
            end
        end
    end
    return nil, nil
end

function H.hasTerm(ctx, terms, fields)
    local field, term = H.findTerm(ctx, terms, fields)
    return field ~= nil, field, term
end

function H.hasTag(tags, wanted)
    for _, tag in ipairs(tags or {}) do
        if tostring(tag) == wanted then return true end
    end
    return false
end

function H.findResultToken(result, tokens)
    local candidates = {}
    if result and result.primary then candidates[#candidates + 1] = result.primary end
    for _, tag in ipairs(result and result.tags or {}) do
        candidates[#candidates + 1] = tag
    end
    for _, tag in ipairs(result and result.expandedTags or {}) do
        candidates[#candidates + 1] = tag
    end
    for _, wanted in ipairs(tokens or {}) do
        for _, candidate in ipairs(candidates) do
            if tostring(candidate) == wanted then return wanted end
        end
    end
    return nil
end

function H.findContextToken(ctx, tokens)
    for _, token in ipairs(tokens or {}) do
        if TagEvidence.has(ctx, token) then return token end
    end
    return nil
end

function H.addEvidence(result, tag, field, term, confidence, metadata)
    result.details = result.details or {}
    result.details.descriptorEvidence = result.details.descriptorEvidence or {}
    local evidence = {
        tag = tag,
        source = "theme_heuristic",
        field = field,
        token = term,
        confidence = confidence,
    }
    for key, value in pairs(metadata or {}) do evidence[key] = value end
    result.details.descriptorEvidence[#result.details.descriptorEvidence + 1] = evidence
end

function H.addSignalTheme(result, tags, tag, field, token, confidence)
    if H.hasTag(tags, tag) then return end
    tags[#tags + 1] = tag
    H.addEvidence(result, tag, field, token, confidence)
end

function H.addRejected(result, tag, field, term, reason)
    result.details = result.details or {}
    result.details.descriptorRejected = result.details.descriptorRejected or {}
    result.details.descriptorRejected[#result.details.descriptorRejected + 1] = {
        tag = tag,
        source = "theme_heuristic",
        field = field,
        token = term,
        reason = reason,
    }
end

function H.number(value, fallback)
    value = tonumber(value)
    return value ~= nil and value or fallback
end

function H.configuredThreshold(sandboxKey, configKey, fallback)
    local vars = Config and Config.sandboxVars or nil
    local value = vars and vars[sandboxKey] or nil
    if value == nil then
        local foodPricing = Config and Config.foodPricing or nil
        value = foodPricing and foodPricing[configKey] or nil
    end
    return math.max(0, H.number(value, fallback))
end

function H.configuredPricingValue(sandboxKey, sectionName, configKey, fallback)
    local vars = Config and Config.sandboxVars or nil
    local value = vars and vars[sandboxKey] or nil
    if value == nil then
        local pricing = Config and Config[sectionName] or nil
        value = pricing and pricing[configKey] or nil
    end
    return math.max(0, H.number(value, fallback))
end

function H.foodValue(ctx, key)
    local value = ctx and ctx[key]
    if value == nil and type(ctx and ctx.foodFacts) == "table" then
        value = ctx.foodFacts[key]
    end
    return H.number(value, nil)
end

function H.isFoodContext(ctx)
    if not ctx then return false end
    if ctx.isFoodInstance == true or ctx.hasFoodNutritionEvidence == true then
        return true
    end

    local category = string.lower(tostring(ctx.displayCategoryLower or ""))
    local itemType = string.lower(tostring(ctx.itemTypeLower or ""))
    local foodType = string.lower(tostring(ctx.foodTypeLower or ctx.foodType or ""))
    local lootType = string.lower(tostring(ctx.lootTypeLower or ctx.lootType or ""))
    return string.find(category, "food", 1, true) ~= nil
        or string.find(category, "beverage", 1, true) ~= nil
        or string.find(itemType, "food", 1, true) ~= nil
        or foodType ~= ""
        or string.find(lootType, "food", 1, true) ~= nil
end

function H.addNumericTheme(ctx, result, tags, tag, field, threshold, confidence)
    local value = H.foodValue(ctx, field)
    if value == nil or value < threshold or H.hasTag(tags, tag) then return end

    tags[#tags + 1] = tag
    H.addEvidence(result, tag, field, ">= " .. tostring(threshold), confidence, {
        value = value, threshold = threshold, operator = ">=",
    })
end

function H.isClothingContext(ctx)
    if not ctx then return false end
    return string.find(tostring(ctx.displayCategoryLower or ""),
        "clothing", 1, true) ~= nil
        or string.find(tostring(ctx.itemTypeLower or ""),
            "clothing", 1, true) ~= nil
        or tostring(ctx.bodyLocationLower or "") ~= ""
end

function H.measuredValue(ctx, valueKey, availableKey)
    local value = H.number(ctx and ctx[valueKey], nil)
    if value == nil then return nil, false end
    -- Explicit false always means "not measured"; omitted flag stays usable.
    if ctx and ctx[availableKey] == false then return value, false end
    return value, true
end

return H
