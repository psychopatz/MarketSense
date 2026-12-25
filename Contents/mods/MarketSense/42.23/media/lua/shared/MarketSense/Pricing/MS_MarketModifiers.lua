-- MarketSense MarketModifiers facade, registry, and audited apply pipeline.
require "MarketSense/MS_Core"
require "MarketSense/MS_Config"
require "MarketSense/MS_HeuristicsDB"
require "MarketSense/Pricing/MS_PricingUtils"
local H = require "MarketSense/Pricing/MS_MarketModifiers_Helpers"
local Fast = require "MarketSense/Pricing/MS_MarketModifiers_Fast"

MarketSense = MarketSense or {}
MarketSense.MarketModifiers = MarketSense.MarketModifiers or {}

local Modifiers = MarketSense.MarketModifiers
local Core = MarketSense.Core
local Config = MarketSense.ItemRuntimeConfig
local DB = MarketSense.HeuristicsDB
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

applyExportedRules()

function Modifiers.apply(ctx, details, value, audit, skipVariation, options)
    options = options or {}
    local rawOnly = options.rawOnly == true
    local working = H.number(value, 0)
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
        summary.overridePrice = H.number(itemRule.price, working)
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
            summary.overridePrice = H.applyVariation(summary.overridePrice, ctx, details, audit, summary)
            summary.variationScope = summary.variationSource ~= "disabled" and "absolute-override" or "disabled"
        else
            summary.variationSource = "disabled"
            summary.variationScope = "disabled"
        end
        return working, summary
    end

    -- Transform parents own market-facing identity; keep child scores mechanical.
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
    working = H.applyRuleFast(working, categoryRule, "category modifier", details, audit, summary, nil)
    local policyCatRule = overlay and overlay.categories and overlay.categories[category] or nil
    if policyCatRule then
        working = H.applyRuleFast(working, {
            add = policyCatRule.add,
            minPrice = policyCatRule.minPrice,
            reason = policyCatRule.reason or "Policy category rule",
        }, "policy category", details, audit, summary, nil)
    end
    summary.categoryAdd = working - beforeCategory

    local subcategory = tostring(H.ensureHierarchy(details) or "General")
    local subcategoryKey = category .. "." .. subcategory
    local subcategoryRule = subcategoryModifiers[subcategoryKey]
    local beforeSubcategory = working
    working = H.applyRuleFast(working, subcategoryRule, "subcategory modifier", details, audit, summary, nil)
    local policySubRule = overlay and overlay.subcategories and overlay.subcategories[subcategoryKey] or nil
    if policySubRule then
        working = H.applyRuleFast(working, policySubRule, "policy subcategory:" .. subcategoryKey, details, audit, summary, nil)
    end
    summary.subcategoryAdd = working - beforeSubcategory

    local rareScale = H.number(Config and Config.pricing and Config.pricing.rarePremiumMultiplier, 1.0)
    local tagList = (details and type(details.expandedTags) == "table" and #details.expandedTags > 0)
        and details.expandedTags
        or H.uniqueTags(details)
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
                local scale = H.RARE_PREMIUM_TAGS[tag] and rareScale or nil
                working = H.applyRuleFast(working, rule, "tag modifier:" .. tag, details, audit, summary, scale)
                if working ~= before then
                    summary.applied[#summary.applied + 1] = tag
                    summary.tagAdd = summary.tagAdd + (working - before)
                end
            end
            local pTagRule = policyTags and policyTags[tag] or nil
            if pTagRule then
                local before = working
                working = H.applyRuleFast(working, pTagRule, "policy tag:" .. tag, details, audit, summary, nil)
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
    working = H.applyRuleFast(working, moduleRule, "module modifier", details, audit, summary, nil)
    local policyModRule = overlay and overlay.mods
        and ((sourceModId and overlay.mods[sourceModId]) or (moduleName and overlay.mods[moduleName])) or nil
    if policyModRule then
        working = H.applyRuleFast(working, policyModRule, "policy mod", details, audit, summary, nil)
    end
    summary.moduleAdd = working - beforeModule

    local registeredItem = itemModifiers[fullType]
    if registeredItem then
        local beforeItem = working
        working = H.applyRuleFast(working, registeredItem, "item modifier:" .. tostring(fullType), details, audit, summary, nil)
        summary.itemAdd = summary.itemAdd + (working - beforeItem)
    elseif itemRule and itemRule ~= policyItemRule then
        local beforeItem = working
        working = H.applyRuleFast(working, itemRule, "item modifier:" .. tostring(fullType), details, audit, summary, nil)
        summary.itemAdd = summary.itemAdd + (working - beforeItem)
    end
    if policyItemRule then
        local beforeItem = working
        working = H.applyRuleFast(working, policyItemRule, "policy item:" .. tostring(fullType), details, audit, summary, nil)
        summary.itemAdd = summary.itemAdd + (working - beforeItem)
    end

    if skipVariation then
        summary.variationSource = "bundle-child"
        summary.variationScope = "bundle-child"
    else
        working = H.applyVariation(working, ctx, details, audit, summary)
    end
    details.marketPricing = summary
    if audit then
        addAudit(audit, "market modifier summary", summary.baseScore, working, Core.deepCopy(summary))
    end
    return working, summary
end

function Modifiers.applyFast(fullType, moduleName, category, subcategory, expandedTags, details, value)
    return Fast.applyFast(Modifiers, fullType, moduleName, category, subcategory, expandedTags, details, value)
end

function Modifiers.getTagModifiers()
    return Core.deepCopy(tagModifiers)
end

Modifiers.applyCategoryBand = H.applyCategoryBand

return Modifiers
