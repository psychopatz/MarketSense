-- MarketSense MarketModifiers pure numeric, rule-application, band, and seed helpers.
local PC_Util = require "PsychopatzCore/Collections/PC_Util"
require "MarketSense/MS_Config"
require "MarketSense/signatures/tags/MS_TagMapper"
require "MarketSense/Pricing/MS_PricingUtils"

local Config = MarketSense.ItemRuntimeConfig
local TagMapper = MarketSense.TagMapper
local Utils = require "MarketSense/Pricing/MS_PricingUtils"
local LeafCurves = require "MarketSense/Pricing/MS_LeafCurves"
local addAudit = Utils.addAudit

local H = {}

H.RARE_PREMIUM_TAGS = {
    ["Rarity.Uncommon"] = true,
    ["Rarity.Rare"] = true,
    ["Rarity.UltraRare"] = true,
    ["Trade.Luxury"] = true,
}

function H.number(value, fallback)
    value = tonumber(value)
    return value ~= nil and value or fallback
end

function H.clamp(value, minimum, maximum)
    return math.max(minimum, math.min(maximum, H.number(value, minimum)))
end

local function categoryAllowed(rule, category)
    if type(rule.categories) ~= "table" or #rule.categories == 0 then return true end
    for _, allowed in ipairs(rule.categories) do
        if tostring(allowed) == tostring(category) then return true end
    end
    return false
end

function H.ensureHierarchy(details)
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
    return H.clamp(heuristic and heuristic.stateFactor or 1, 0, 1.5)
end

function H.applyRuleFast(value, rule, label, details, audit, summary, rareScale)
    if type(rule) ~= "table" or not categoryAllowed(rule, details and details.category) then
        return value
    end

    local working = value
    local rawAdd = H.number(rule.add, 0)
    local rawMult = math.max(0, H.number(rule.mult, 1))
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
        working = math.max(working, H.number(minimum, working))
        if audit then
            addAudit(audit, label .. " min", before, working, { reason = rule.reason })
        end
    end
    return working
end

function H.uniqueTags(details)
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
    PC_Util.sort(values)
    return values
end

function H.hashUnit(text)
    local hash = 5381
    text = tostring(text or "")
    for index = 1, #text do
        hash = (hash * 33 + string.byte(text, index)) % 4294967296
    end
    return hash / 4294967296, hash
end

function H.seedInfo()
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

function H.applyCategoryBand(value, details, audit, summary)
    summary = summary or {}
    local pricing = Config and Config.pricing or {}
    local rareScale = H.number(pricing.rarePremiumMultiplier, 1.0)
    local before = value

    -- Stage 3 Bundle <-> Unit conservation: resolved bundles bypass the leaf curve
    -- and inherit exact round(UnitIntrinsic * Yield * 0.88).
    local conserved = details and tonumber(details._conservedBundlePrice) or nil
    if conserved ~= nil and conserved > 0 then
        value = conserved
        if type(details) == "table" then
            details.intrinsicDollarPrice = conserved
        end
        summary.categoryBand = {
            category = details and details.category or "Misc",
            bandKey = "bundle_conserved",
            min = conserved,
            max = conserved,
            kVanilla = 1,
            response = 1,
            exponent = 1,
            progress = 1,
            basePrice = conserved,
            craftMultiplier = 1,
            rarityMultiplier = 1,
            saturated = false,
            overflow = false,
        }
        addAudit(audit, "bundle conservation", before, value, summary.categoryBand)
        return value
    end

    local intrinsicPrice, curveSummary = LeafCurves.evaluate(value, details, rareScale)
    -- Reusable cookware vessel floor: a dish served in a reusable pot/pan/bowl
    -- must be worth at least its food value + 85% of the empty vessel's value.
    if type(ctx) == "table" and type(details) == "table"
        and details.category == "Food"
        and details._conservedBundlePrice == nil
        and details._evaluatingReusableVessel ~= true
    then
        local rep = tostring(ctx.replaceOnUse or "")
        if rep ~= "" then
            local repL = string.lower(rep)
            local isDisposable = string.find(repL, "tincanempty", 1, true) ~= nil
                or string.find(repL, "canempty", 1, true) ~= nil
                or string.find(repL, "wrapper", 1, true) ~= nil
                or string.find(repL, "trash", 1, true) ~= nil
                or string.find(repL, "garbage", 1, true) ~= nil
                or string.find(repL, "paperbag", 1, true) ~= nil
                or string.find(repL, "emptybottle", 1, true) ~= nil
            if not isDisposable
                and MarketSense.PropertyReader and MarketSense.Pricing
                and type(MarketSense.PropertyReader.buildContext) == "function"
                and type(MarketSense.Pricing.calculateDetails) == "function"
            then
                local repFull = string.find(rep, ".", 1, true) and rep or ("Base." .. rep)
                if repFull ~= ctx.fullType then
                    local vesselCtx = MarketSense.PropertyReader.buildContext(repFull)
                    if type(vesselCtx) == "table" and vesselCtx.item ~= nil then
                        local vDetails = MarketSense.Pricing.calculateDetails(
                            vesselCtx, false, nil, { evaluatingReusableVessel = true }
                        )
                        local vPrice = type(vDetails) == "table"
                            and tonumber(vDetails.intrinsicDollarPrice or vDetails.price) or 0
                        if vPrice >= 4 then
                            intrinsicPrice = intrinsicPrice + (vPrice * 0.85)
                            details._conservedBundlePrice = math.max(1, math.floor(intrinsicPrice + 0.5))
                            details.reusableVesselType = repFull
                            details.reusableVesselValue = vPrice
                        end
                    end
                end
            end
        end
    end
    summary.categoryBand = curveSummary
    if type(details) == "table" then
        details.intrinsicDollarPrice = intrinsicPrice
        details.saturated = curveSummary.saturated == true
        if type(details.priceHeuristic) == "table" then
            details.priceHeuristic.leafBand = curveSummary
            details.priceHeuristic.kVanilla = curveSummary.kVanilla
            details.priceHeuristic.basePrice = curveSummary.basePrice
            details.priceHeuristic.craftMultiplier = curveSummary.craftMultiplier
            details.priceHeuristic.rarityMultiplier = curveSummary.rarityMultiplier
            details.priceHeuristic.tradeMultiplier = curveSummary.tradeMultiplier
            details.priceHeuristic.saturated = curveSummary.saturated == true
        end
    end
    addAudit(audit, "leaf asymptotic curve", before, intrinsicPrice, curveSummary)
    return intrinsicPrice
end

function H.applyVariation(value, ctx, details, audit, summary)
    local pricing = Config and Config.pricing or {}
    local enabled = pricing.variationEnabled ~= false
    local strength = H.clamp(pricing.variationStrength or 0, 0, 0.50)
    if not enabled or strength <= 0 then
        summary.variationMultiplier = 1
        summary.variationSource = "disabled"
        return value
    end

    local seed, source = H.seedInfo()
    local salt = tostring(pricing.variationSalt or 1)
    local itemKey = tostring(ctx and ctx.fullType or details and details.fullType or "")
    local unit, seedHash = H.hashUnit(seed .. "|MarketSensePrice|" .. itemKey .. "|" .. salt)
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

return H
