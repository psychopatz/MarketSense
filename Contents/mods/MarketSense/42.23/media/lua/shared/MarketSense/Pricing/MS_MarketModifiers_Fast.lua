-- MarketSense MarketModifiers zero-allocation fast path for catalog batch finalization.
require "MarketSense/MS_Config"
require "MarketSense/MS_HeuristicsDB"
local H = require "MarketSense/Pricing/MS_MarketModifiers_Helpers"

local Config = MarketSense.ItemRuntimeConfig
local DB = MarketSense.HeuristicsDB

local Fast = {}

function Fast.applyFast(modifiers, fullType, moduleName, category, subcategory, expandedTags, details, value)
    local working = H.number(value, 0)
    local overlay = modifiers._policyOverlay
    local tagModifiers = modifiers.tagModifiers
    local categoryModifiers = modifiers.categoryModifiers
    local subcategoryModifiers = modifiers.subcategoryModifiers
    local itemModifiers = modifiers.itemModifiers

    local policyItemRule = overlay and overlay.items and overlay.items[fullType] or nil
    local itemRule = policyItemRule or itemModifiers[fullType] or DB.getItem(fullType)
    if itemRule and itemRule.price ~= nil then
        local overridePrice = H.number(itemRule.price, working)
        if Config and Config.pricing and Config.pricing.variationAbsoluteOverrides == true then
            overridePrice = H.applyVariation(overridePrice, nil, details, nil, {})
        end
        return overridePrice, true
    end

    local catRule = categoryModifiers[category] or DB.getCategory(category)
    if catRule then
        working = H.applyRuleFast(working, catRule, "", details, nil, nil, nil)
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
            working = H.applyRuleFast(working, subRule, "", details, nil, nil, nil)
        end
        local policySubRule = overlay and overlay.subcategories and overlay.subcategories[subKey] or nil
        if policySubRule then
            working = H.applyRuleFast(working, policySubRule, "", details, nil, nil, nil)
        end
    end

    local rareScale = H.number(Config and Config.pricing and Config.pricing.rarePremiumMultiplier, 1.0)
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
                working = H.applyRuleFast(working, rule, "", details, nil, nil, H.RARE_PREMIUM_TAGS[tag] and rareScale or nil)
            end
            local pTagRule = policyTags and policyTags[tag] or nil
            if pTagRule then
                working = H.applyRuleFast(working, pTagRule, "", details, nil, nil, nil)
            end
        end
    end

    local modRule = DB.getModule(moduleName)
    if modRule then
        working = H.applyRuleFast(working, modRule, "", details, nil, nil, nil)
    end
    local sourceModId = details and details.sourceModId or nil
    local policyModRule = overlay and overlay.mods
        and ((sourceModId and overlay.mods[sourceModId]) or (moduleName and overlay.mods[moduleName])) or nil
    if policyModRule then
        working = H.applyRuleFast(working, policyModRule, "", details, nil, nil, nil)
    end

    if itemRule and itemRule ~= policyItemRule then
        working = H.applyRuleFast(working, itemRule, "", details, nil, nil, nil)
    end
    if policyItemRule then
        working = H.applyRuleFast(working, policyItemRule, "", details, nil, nil, nil)
    end

    local pricing = Config and Config.pricing or {}
    local strength = H.clamp(pricing.variationStrength or 0, 0, 0.50)
    if pricing.variationEnabled ~= false and strength > 0 then
        local seed = H.seedInfo()
        local salt = tostring(pricing.variationSalt or 1)
        local unit = H.hashUnit(seed .. "|MarketSensePrice|" .. tostring(fullType) .. "|" .. salt)
        working = working * (1 + ((unit * 2) - 1) * strength)
    end

    return working, false
end

return Fast
