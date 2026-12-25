local PC_Util = require "PsychopatzCore/Collections/PC_Util"
require "MarketSense/MS_Core"
require "MarketSense/MS_Config"
require "MarketSense/MS_HeuristicsDB"
require "MarketSense/signatures/tags/MS_TagMapper"
require "MarketSense/Pricing/MS_PricingUtils"

local function _sortAsc(left, right)
    return left < right
end

MarketSense = MarketSense or {}
MarketSense.MarketModifiers = MarketSense.MarketModifiers or {}

local Modifiers = MarketSense.MarketModifiers
local Core = MarketSense.Core
local Config = MarketSense.ItemRuntimeConfig
local DB = MarketSense.HeuristicsDB
local TagMapper = MarketSense.TagMapper
local Utils = require "MarketSense/Pricing/MS_PricingUtils"
local addAudit = Utils.addAudit

local defaults = require "MarketSense/Pricing/MS_MarketModifiers_Data"
local tagModifiers = Modifiers.tagModifiers or {}
local categoryModifiers = Modifiers.categoryModifiers or {}
local subcategoryModifiers = Modifiers.subcategoryModifiers or {}
local itemModifiers = Modifiers.itemModifiers or {}

Modifiers.version = defaults.version or 1
Modifiers.tagModifiers = tagModifiers
Modifiers.categoryModifiers = categoryModifiers
Modifiers.subcategoryModifiers = subcategoryModifiers
Modifiers.itemModifiers = itemModifiers
Modifiers._policyOverlay = Modifiers._policyOverlay or nil

function Modifiers.setPolicyOverlay(compiled)
    Modifiers._policyOverlay = type(compiled) == "table" and compiled or nil
    return true
end

function Modifiers.getPolicyOverlay()
    return Modifiers._policyOverlay
end

local function copyRule(rule)
    return type(rule) == "table" and Core.deepCopy(rule) or {}
end

local function mergeRule(target, source)
    for key, value in pairs(source or {}) do
        if value ~= nil then target[key] = Core.deepCopy(value) end
    end
    return target
end

local function loadDefaults()
    for key, rule in pairs(defaults.tagModifiers or {}) do
        tagModifiers[key] = mergeRule(copyRule(tagModifiers[key]), rule)
    end
    for key, rule in pairs(defaults.categoryModifiers or {}) do
        categoryModifiers[key] = mergeRule(copyRule(categoryModifiers[key]), rule)
    end
    for key, rule in pairs(defaults.subcategoryModifiers or {}) do
        subcategoryModifiers[key] = mergeRule(copyRule(subcategoryModifiers[key]), rule)
    end
    for key, rule in pairs(defaults.itemModifiers or {}) do
        itemModifiers[key] = mergeRule(copyRule(itemModifiers[key]), rule)
    end
end

loadDefaults()

local function applyExportedRules()
    local exported = Config and Config.marketModifiers or nil
    if type(exported) ~= "table" then return end
    for key, rule in pairs(exported.tag_modifiers or exported.tagModifiers or {}) do
        Modifiers.registerTag(key, rule)
    end
    for key, rule in pairs(exported.category_modifiers or exported.categoryModifiers or {}) do
        Modifiers.registerCategory(key, rule)
    end
    for key, rule in pairs(exported.subcategory_modifiers or exported.subcategoryModifiers or {}) do
        Modifiers.registerSubcategory(key, rule)
    end
    for key, rule in pairs(exported.item_modifiers or exported.itemModifiers or {}) do
        Modifiers.registerItem(key, rule)
    end
end

function Modifiers.registerTag(tag, rule)
    if type(tag) == "string" and tag ~= "" and type(rule) == "table" then
        tagModifiers[tag] = mergeRule(copyRule(tagModifiers[tag]), rule)
        return tagModifiers[tag]
    end
end

function Modifiers.registerCategory(category, rule)
    if type(category) == "string" and category ~= "" and type(rule) == "table" then
        categoryModifiers[category] = mergeRule(copyRule(categoryModifiers[category]), rule)
        return categoryModifiers[category]
    end
end

function Modifiers.registerSubcategory(subcategory, rule)
    if type(subcategory) == "string" and subcategory ~= "" and type(rule) == "table" then
        subcategoryModifiers[subcategory] = mergeRule(
            copyRule(subcategoryModifiers[subcategory]), rule
        )
        return subcategoryModifiers[subcategory]
    end
end

function Modifiers.registerItem(fullType, rule)
    if type(fullType) == "string" and fullType ~= "" and type(rule) == "table" then
        itemModifiers[fullType] = mergeRule(copyRule(itemModifiers[fullType]), rule)
        return itemModifiers[fullType]
    end
end

applyExportedRules()

local function number(value, fallback)
    value = tonumber(value)
    return value ~= nil and value or fallback
end

local function clamp(value, minimum, maximum)
    return math.max(minimum, math.min(maximum, number(value, minimum)))
end

local RARE_PREMIUM_TAGS = {
    ["Rarity.Uncommon"] = true,
    ["Rarity.Rare"] = true,
    ["Rarity.UltraRare"] = true,
    ["Rarity.Legendary"] = true,
    ["Quality.Luxury"] = true,
}

local function categoryAllowed(rule, category)
    if type(rule.categories) ~= "table" or #rule.categories == 0 then return true end
    for _, allowed in ipairs(rule.categories) do
        if tostring(allowed) == tostring(category) then return true end
    end
    return false
end

local function ensureHierarchy(details)
    details = details or {}
    if details.subcategory and details.subcategory ~= "" then
        return details.subcategory
    end
    local definition = TagMapper and TagMapper.getDefinition
        and TagMapper.getDefinition(details.primary) or nil
    local subcategory = type(definition) == "table"
        and definition.subcategory or "General"
    details.subcategory = subcategory
    if type(definition) == "table" then
        details.leaf = details.leaf or definition.leaf
        details.primaryPrefix = details.primaryPrefix or definition.primaryPrefix
    end
    return subcategory
end

local function stateScale(details, rule)
    if rule.stateScaled ~= true then return 1 end
    local heuristic = details and details.priceHeuristic or nil
    return clamp(heuristic and heuristic.stateFactor or 1, 0, 1.5)
end

local function applyRuleFast(value, rule, label, details, audit, summary, rareScale)
    if type(rule) ~= "table" or not categoryAllowed(rule, details and details.category) then
        return value
    end

    local working = value
    local rawAdd = number(rule.add, 0)
    local rawMult = math.max(0, number(rule.mult, 1))
    if rareScale ~= nil and rareScale ~= 1 then
        if rawAdd > 0 then rawAdd = rawAdd * rareScale end
        if rawMult > 1 then rawMult = 1 + ((rawMult - 1) * rareScale) end
    end
    local add = rawAdd * stateScale(details, rule)
    if rule.add ~= nil and add ~= 0 then
        local before = working
        working = working + add
        if summary then summary.add = summary.add + add end
        if audit then
            addAudit(audit, label .. " add", before, working, {
                configured = rawAdd,
                stateScale = stateScale(details, rule),
                reason = rule.reason,
            })
        end
    end
    if rule.mult ~= nil and rawMult ~= 1 then
        local before = working
        working = working * rawMult
        if summary then summary.mult = summary.mult * rawMult end
        if audit then
            addAudit(audit, label .. " mult", before, working, {
                configured = rawMult,
                reason = rule.reason,
            })
        end
    end
    local minimum = rule.minPrice or rule.min
    if minimum ~= nil then
        local before = working
        working = math.max(working, number(minimum, working))
        if audit then
            addAudit(audit, label .. " min", before, working, { reason = rule.reason })
        end
    end
    return working
end

local function uniqueTags(details)
    local values = {}
    local seen = {}
    local function append(tag)
        tag = tostring(tag or "")
        if tag ~= "" and not seen[tag] then
            seen[tag] = true
            values[#values + 1] = tag
        end
    end
    for _, tag in ipairs(details and details.tags or {}) do append(tag) end
    for _, tag in ipairs(details and details.expandedTags or {}) do append(tag) end
    PC_Util.sort(values, _sortAsc)
    return values
end

local function categoryAnchor(details)
    local heuristic = details and details.priceHeuristic or {}
    local anchor = number(heuristic.anchor, 0)
    if anchor > 0 then return anchor, "heuristic.anchor" end

    local keyByCategory = {
        Food = "foodPricing", Beverage = "foodPricing", Liquid = "liquidPricing",
        Resource = "resourcePricing", Misc = "miscPricing", Weapon = "weaponPricing",
        Literature = "literaturePricing", Clothing = "clothingPricing",
        Container = "containerPricing", Electronics = "electronicsPricing",
        Medical = "medicalPricing", Building = "buildingPricing", Tool = "toolPricing",
    }
    local config = Config and Config[keyByCategory[details and details.category] or ""] or nil
    anchor = number(config and config.anchor, 0)
    if anchor > 0 then return anchor, "category.anchor" end
    anchor = number(Utils.CATEGORY_BASE_SCORES[details and details.category], 0)
    return anchor, "category.base"
end

local function hashUnit(text)
    local hash = 5381
    text = tostring(text or "")
    for index = 1, #text do
        hash = (hash * 33 + string.byte(text, index)) % 4294967296
    end
    return hash / 4294967296, hash
end

local function seedInfo()
    if WorldGenParams and WorldGenParams.INSTANCE then
        local params = WorldGenParams.INSTANCE
        if type(params.getSeedString) == "function" then
            local seedString = params:getSeedString()
            if seedString ~= nil and tostring(seedString) ~= "" then
                return tostring(seedString), "WorldGenParams.seedString"
            end
        end
        if type(params.getSeed) == "function" then
            local seed = params:getSeed()
            if seed ~= nil then return tostring(seed), "WorldGenParams.seed" end
        end
    end
    return "MarketSense", "fallback"
end

local function applyAnchorSpread(value, details, audit, summary)
    if details and details.priceBandApplied == true then return value end
    local strength = clamp(Config and Config.pricing and Config.pricing.contrastStrength or 0, 0, 0.50)
    local anchor, anchorSource = categoryAnchor(details)
    if strength <= 0 or anchor <= 0 or value <= 0 then return value end

    local ratio = clamp(value / anchor, 0.25, 4.0)
    local spread = ratio ^ (1 + strength)
    local before = value
    value = value * spread / ratio
    summary.anchor = anchor
    summary.anchorSource = anchorSource
    summary.anchorSpreadMultiplier = spread / ratio
    addAudit(audit, "anchor contrast", before, value, {
        anchor = anchor,
        anchorSource = anchorSource,
        ratio = ratio,
        strength = strength,
        multiplier = spread / ratio,
    })
    return value
end

local function applyCategoryBand(value, details, audit, summary)
    summary = summary or {}
    local pricing = Config and Config.pricing or {}
    local bands = pricing.categoryBands or {}
    local category = details and details.category or "Misc"
    local band = bands[category]
    if type(band) ~= "table" then return value end

    local minimum = math.max(0, number(band.min, 0))
    local maximum = math.max(minimum, number(band.max, minimum))
    local response = math.max(0.01, number(band.response, 1))
    local exponent = clamp(number(band.exponent, 1), 0.25, 2.0)
    local score = math.max(0, number(value, 0))
    local progress = (score / response) ^ exponent
    local before = value
    value = minimum + ((maximum - minimum) * progress)
    summary.categoryBand = {
        category = category,
        min = minimum,
        max = maximum,
        response = response,
        exponent = exponent,
        progress = progress,
        overflow = progress > 1,
    }
    addAudit(audit, "category price band", before, value, summary.categoryBand)
    return value
end

local function applyVariation(value, ctx, details, audit, summary)
    local pricing = Config and Config.pricing or {}
    local enabled = pricing.variationEnabled ~= false
    local strength = clamp(pricing.variationStrength or 0, 0, 0.50)
    if not enabled or strength <= 0 then
        summary.variationMultiplier = 1
        summary.variationSource = "disabled"
        return value
    end

    local seed, source = seedInfo()
    local salt = tostring(pricing.variationSalt or 1)
    local itemKey = tostring(ctx and ctx.fullType or details and details.fullType or "")
    local unit, seedHash = hashUnit(seed .. "|MarketSensePrice|" .. itemKey .. "|" .. salt)
    local multiplier = 1 + ((unit * 2) - 1) * strength
    local before = value
    value = value * multiplier
    summary.variationMultiplier = multiplier
    summary.variationSource = source
    summary.variationSeedHash = seedHash
    summary.variationStrength = strength
    summary.variationSalt = salt
    summary.variationScope = details and details.yieldResolution
        and details.yieldResolution.status == "resolved" and "aggregate" or "item"
    addAudit(audit, "save-seed variation", before, value, {
        seedSource = source,
        seedHash = seedHash,
        strength = strength,
        salt = salt,
        multiplier = multiplier,
        scope = summary.variationScope,
    })
    return value
end

function Modifiers.apply(ctx, details, value, audit, skipVariation, options)
    options = options or {}
    local rawOnly = options.rawOnly == true
    local working = number(value, 0)
    local summary = {
        baseScore = working,
        add = 0,
        mult = 1,
        anchor = nil,
        anchorSource = nil,
        anchorSpreadMultiplier = 1,
        categoryBand = nil,
        tagAdd = 0,
        tagMultiplier = 1,
        categoryAdd = 0,
        categoryMultiplier = 1,
        subcategoryAdd = 0,
        subcategoryMultiplier = 1,
        moduleAdd = 0,
        moduleMultiplier = 1,
        itemAdd = 0,
        itemMultiplier = 1,
        variationMultiplier = 1,
        applied = {},
        variationScope = "item",
        rawOnly = rawOnly,
    }

    local overlay = Modifiers._policyOverlay
    local fullType = ctx and ctx.fullType or (details and details.fullType) or ""
    local policyItemRule = overlay and overlay.items and overlay.items[fullType] or nil
    local itemRule = policyItemRule or itemModifiers[fullType] or DB.getItem(fullType)
    if itemRule and itemRule.price ~= nil then
        summary.absoluteOverride = true
        summary.overrideReason = itemRule.reason or "Exact item price override"
        summary.overridePrice = number(itemRule.price, working)
        details.marketPricing = summary
        addAudit(audit, "absolute item override", working, working, {
            price = itemRule.price,
            reason = summary.overrideReason,
        })
        if skipVariation then
            summary.variationSource = "bundle-child"
            summary.variationScope = "bundle-child"
        elseif Config and Config.pricing
            and Config.pricing.variationAbsoluteOverrides == true then
            summary.overridePrice = applyVariation(summary.overridePrice, ctx, details, audit, summary)
            if summary.variationSource ~= "disabled" then
                summary.variationScope = "absolute-override"
            else
                summary.variationScope = "disabled"
            end
        else
            summary.variationSource = "disabled"
            summary.variationScope = "disabled"
        end
        return working, summary
    end

    -- Transform parents own the market-facing identity.  A child score is
    -- therefore deliberately kept mechanical here; applying the child's
    -- category, subcategory, tags, and variation would charge those semantic
    -- adjustments again when the parent is finalized.
    if rawOnly then
        summary.variationSource = "raw-only"
        summary.variationScope = "raw-only"
        details.marketPricing = summary
        addAudit(audit, "raw mechanical child score", working, working)
        return working, summary
    end

    local category = tostring(details and details.category or "Misc")
    local categoryRule = categoryModifiers[category] or DB.getCategory(category)
    local beforeCategory = working
    working = applyRuleFast(
        working,
        categoryRule,
        "category modifier",
        details,
        audit,
        summary,
        nil
    )
    local policyCatRule = overlay and overlay.categories and overlay.categories[category] or nil
    if policyCatRule then
        -- Note: policyCatRule.mult (pricePercent) is already layered into Config.pricing.categoryMultipliers.
        working = applyRuleFast(working, {
            add = policyCatRule.add,
            minPrice = policyCatRule.minPrice,
            reason = policyCatRule.reason or "Policy category rule",
        }, "policy category", details, audit, summary, nil)
    end
    summary.categoryAdd = working - beforeCategory

    local subcategory = tostring(ensureHierarchy(details) or "General")
    local subcategoryKey = category .. "." .. subcategory
    local subcategoryRule = subcategoryModifiers[subcategoryKey]
    local beforeSubcategory = working
    working = applyRuleFast(
        working,
        subcategoryRule,
        "subcategory modifier",
        details,
        audit,
        summary,
        nil
    )
    local policySubRule = overlay and overlay.subcategories and overlay.subcategories[subcategoryKey] or nil
    if policySubRule then
        working = applyRuleFast(working, policySubRule, "policy subcategory:" .. subcategoryKey, details, audit, summary, nil)
    end
    summary.subcategoryAdd = working - beforeSubcategory

    local rareScale = number(Config and Config.pricing and Config.pricing.rarePremiumMultiplier, 1.0)
    local tagList = (details and type(details.expandedTags) == "table" and #details.expandedTags > 0)
        and details.expandedTags
        or uniqueTags(details)
    local seenTags = {}
    local policyTags = overlay and overlay.tags or nil
    for index = 1, #tagList do
        local tag = tostring(tagList[index] or "")
        if tag ~= "" and not seenTags[tag] then
            seenTags[tag] = true
            local rule = tagModifiers[tag]
            if not rule then
                local dbRule = DB.getTag(tag)
                if dbRule and (dbRule.priceModifier == true or dbRule.add ~= nil or dbRule.mult ~= nil) then
                    rule = dbRule
                end
            end
            if rule then
                local before = working
                local scale = RARE_PREMIUM_TAGS[tag] and rareScale or nil
                working = applyRuleFast(working, rule, "tag modifier:" .. tag, details, audit, summary, scale)
                if working ~= before then
                    summary.applied[#summary.applied + 1] = tag
                    summary.tagAdd = summary.tagAdd + (working - before)
                end
            end
            local pTagRule = policyTags and policyTags[tag] or nil
            if pTagRule then
                local before = working
                working = applyRuleFast(working, pTagRule, "policy tag:" .. tag, details, audit, summary, nil)
                if working ~= before then
                    summary.applied[#summary.applied + 1] = "policy:" .. tag
                    summary.tagAdd = summary.tagAdd + (working - before)
                end
            end
        end
    end

    local moduleName = ctx and ctx.moduleName or (details and details.moduleName)
    local sourceModId = ctx and ctx.sourceModId or (details and details.sourceModId)
    local moduleRule = DB.getModule(moduleName)
    local beforeModule = working
    working = applyRuleFast(working, moduleRule, "module modifier", details, audit, summary, nil)
    local policyModRule = overlay and overlay.mods
        and ((sourceModId and overlay.mods[sourceModId]) or (moduleName and overlay.mods[moduleName])) or nil
    if policyModRule then
        working = applyRuleFast(working, policyModRule, "policy mod", details, audit, summary, nil)
    end
    summary.moduleAdd = working - beforeModule

    local registeredItem = itemModifiers[fullType]
    if registeredItem then
        local beforeItem = working
        working = applyRuleFast(working, registeredItem, "item modifier:" .. tostring(fullType), details, audit, summary, nil)
        summary.itemAdd = summary.itemAdd + (working - beforeItem)
    elseif itemRule and itemRule ~= policyItemRule then
        local beforeItem = working
        working = applyRuleFast(working, itemRule, "item modifier:" .. tostring(fullType), details, audit, summary, nil)
        summary.itemAdd = summary.itemAdd + (working - beforeItem)
    end
    if policyItemRule then
        local beforeItem = working
        working = applyRuleFast(working, policyItemRule, "policy item:" .. tostring(fullType), details, audit, summary, nil)
        summary.itemAdd = summary.itemAdd + (working - beforeItem)
    end

    if skipVariation then
        summary.variationSource = "bundle-child"
        summary.variationScope = "bundle-child"
    else
        working = applyVariation(working, ctx, details, audit, summary)
    end
    details.marketPricing = summary
    if audit then
        addAudit(audit, "market modifier summary", summary.baseScore, working, Core.deepCopy(summary))
    end
    return working, summary
end

-- Zero-allocation fast path for catalog batch finalization (no audit/summary tables).
function Modifiers.applyFast(fullType, moduleName, category, subcategory, expandedTags, details, value)
    local working = number(value, 0)
    local overlay = Modifiers._policyOverlay
    local policyItemRule = overlay and overlay.items and overlay.items[fullType] or nil
    local itemRule = policyItemRule or itemModifiers[fullType] or DB.getItem(fullType)
    if itemRule and itemRule.price ~= nil then
        local overridePrice = number(itemRule.price, working)
        if Config and Config.pricing and Config.pricing.variationAbsoluteOverrides == true then
            overridePrice = applyVariation(overridePrice, nil, details, nil, {})
        end
        return overridePrice, true
    end

    local catRule = categoryModifiers[category] or DB.getCategory(category)
    if catRule then
        working = applyRuleFast(working, catRule, "", details, nil, nil, nil)
    end
    local policyCatRule = overlay and overlay.categories and overlay.categories[category] or nil
    if policyCatRule then
        if policyCatRule.add and policyCatRule.add ~= 0 then
            working = working + policyCatRule.add
        end
        if policyCatRule.minPrice then
            working = math.max(working, policyCatRule.minPrice)
        end
    end

    if subcategory and subcategory ~= "" then
        local subKey = category .. "." .. subcategory
        local subRule = subcategoryModifiers[subKey]
        if subRule then
            working = applyRuleFast(working, subRule, "", details, nil, nil, nil)
        end
        local policySubRule = overlay and overlay.subcategories and overlay.subcategories[subKey] or nil
        if policySubRule then
            working = applyRuleFast(working, policySubRule, "", details, nil, nil, nil)
        end
    end

    local rareScale = number(Config and Config.pricing and Config.pricing.rarePremiumMultiplier, 1.0)
    local policyTags = overlay and overlay.tags or nil
    if type(expandedTags) == "table" then
        for i = 1, #expandedTags do
            local tag = expandedTags[i]
            local rule = tagModifiers[tag]
            if not rule then
                local dbRule = DB.getTag(tag)
                if dbRule and (dbRule.priceModifier == true or dbRule.add ~= nil or dbRule.mult ~= nil) then
                    rule = dbRule
                end
            end
            if rule then
                working = applyRuleFast(working, rule, "", details, nil, nil, RARE_PREMIUM_TAGS[tag] and rareScale or nil)
            end
            local pTagRule = policyTags and policyTags[tag] or nil
            if pTagRule then
                working = applyRuleFast(working, pTagRule, "", details, nil, nil, nil)
            end
        end
    end

    local modRule = DB.getModule(moduleName)
    if modRule then
        working = applyRuleFast(working, modRule, "", details, nil, nil, nil)
    end
    local sourceModId = details and details.sourceModId or nil
    local policyModRule = overlay and overlay.mods
        and ((sourceModId and overlay.mods[sourceModId]) or (moduleName and overlay.mods[moduleName])) or nil
    if policyModRule then
        working = applyRuleFast(working, policyModRule, "", details, nil, nil, nil)
    end

    if itemRule and itemRule ~= policyItemRule then
        working = applyRuleFast(working, itemRule, "", details, nil, nil, nil)
    end
    if policyItemRule then
        working = applyRuleFast(working, policyItemRule, "", details, nil, nil, nil)
    end

    local pricing = Config and Config.pricing or {}
    local strength = clamp(pricing.variationStrength or 0, 0, 0.50)
    if pricing.variationEnabled ~= false and strength > 0 then
        local seed = seedInfo()
        local salt = tostring(pricing.variationSalt or 1)
        local unit = hashUnit(seed .. "|MarketSensePrice|" .. tostring(fullType) .. "|" .. salt)
        working = working * (1 + ((unit * 2) - 1) * strength)
    end

    return working, false
end

function Modifiers.getTagModifiers()
    return Core.deepCopy(tagModifiers)
end

-- Category bands are a balance-stage conversion from heuristic score to
-- currency. Keeping this separate from semantic modifiers lets callers and
-- tests inspect raw modifier behavior without silently changing the unit.
Modifiers.applyCategoryBand = applyCategoryBand

return Modifiers
