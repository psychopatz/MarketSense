require "MarketSense/MS_Config"
require "MarketSense/MS_TagUtils"
require "MarketSense/MS_Core"
require "MarketSense/Pricing/MS_YieldResolver"
require "MarketSense/Pricing/MS_PricingUtils"
require "MarketSense/Pricing/MS_TransformPricing"
require "MarketSense/MS_FoodVariantEvidence"

MarketSense = MarketSense or {}
MarketSense.FoodPricing = MarketSense.FoodPricing or {}

local FoodPricing = MarketSense.FoodPricing
local Config = MarketSense.ItemRuntimeConfig
local TagUtils = MarketSense.TagUtils
local Core = MarketSense.Core
local YieldResolver = MarketSense.YieldResolver
local Utils = require "MarketSense/Pricing/MS_PricingUtils"
local TransformPricing = MarketSense.TransformPricing
local FoodVariantEvidence = MarketSense.FoodVariantEvidence

local function buildVariantContext(fullType)
    return MarketSense.PropertyReader.buildContext(fullType, nil, true)
end

local DEFAULTS = {
    model = "food_v2",
    anchor = 55.0,
    floor = 1.0,
    -- Food.getHungerChange/getThirstChange expose native values. Item scripts
    -- store those two fields in hundredths (for example -30 becomes -0.30).
    hungerScale = 0.30,
    thirstScale = 0.30,
    caloriesScale = 600.0,
    proteinsScale = 25.0,
    hungerWeight = 0.45,
    thirstWeight = 0.15,
    caloriesWeight = 0.25,
    proteinWeight = 0.15,
    maxHungerUnits = 7.0,
    maxThirstUnits = 6.0,
    maxCaloriesUnits = 7.0,
    maxProteinUnits = 4.0,
    minimumRationUnits = 0.25,
    moodBenefitWeight = 0.030,
    moodPenaltyWeight = 0.035,
    moodFloor = 0.25,
    moodCeiling = 1.60,
    weightPenalty = 0.035,
    bulkFloor = 0.75,
    shelfLifeFloor = 0.90,
    shelfLifeCeiling = 1.15,
    shelfLifeDaysScale = 30.0,
    freshnessFloor = 0.45,
    rottenMultiplier = 0.08,
    ingredientMultiplier = 0.40,
    sealedReserveMultiplier = 0.95,
    sealedPreservationMultiplier = 1.20,
    openedPenalty = 0.72,
    candyMultiplier = 1.00,
    spiceMultiplier = 0.65,
    insectMultiplier = 0.25,
    petFoodMultiplier = 0.22,
    seedMultiplier = 0.20,
    preservedMultiplier = 1.05,
    cannedMultiplier = 1.08,
    packagedMultiplier = 1.03,
    uncookedMultiplier = 0.85,
    cookedMultiplier = 1.15,
    burntMultiplier = 0.45,
    harmfulChangeMultiplier = 0.015,
    harmfulChangeFloor = 0.65,
    -- A crisis market prices sealed rations and dependable bulk supplies
    -- close to the value of their contents, with the quantity curve handling
    -- the package discount.
    bundleMultiplier = 1.0,
    bundlePremium = 0.0,
}

local function number(value, fallback)
    value = tonumber(value)
    if value == nil then return fallback end
    return value
end

local function clamp(value, minimum, maximum)
    return math.max(minimum, math.min(maximum, value))
end

local function settings()
    local configured = Config and Config.foodPricing
    if type(configured) ~= "table" then
        return DEFAULTS
    end

    local result = {}
    for key, fallback in pairs(DEFAULTS) do
        result[key] = configured[key] ~= nil and configured[key] or fallback
    end
    return result
end

local function tagPresent(details, tag)
    return TagUtils.hasTag(details.expandedTags or details.tags or {}, tag)
end

local function isOpenedFood(ctx)
    if ctx and (ctx.isOpenedFood == true or ctx.isOpened == true) then
        return true
    end
    local fullType = string.lower(tostring(ctx and ctx.fullType or ""))
    return string.sub(fullType, -5) == "open"
        or string.sub(fullType, -6) == "opened"
end

local function hasVariantNutrition(ctx, details)
    -- Native nutrition is not variant evidence: ordinary fresh food also has
    -- hasFoodNutritionEvidence=true. Only trust the explicit opened-variant
    -- audit, otherwise a normal ingredient could be upgraded to a sealed
    -- package by accident.
    local evidence = ctx and ctx.foodVariantEvidence or nil
    if type(evidence) ~= "table" then
        evidence = details and details.foodVariantEvidence or nil
    end
    if type(evidence) ~= "table" then return false end
    return (evidence.status == "verified" or evidence.status == "corroborated")
        and type(evidence.fields) == "table" and #evidence.fields > 0
end

local function foodState(ctx, details)
    if isOpenedFood(ctx) then return "opened" end
    if hasVariantNutrition(ctx, details) then return "sealed" end
    return "fresh"
end

local function signedValue(ctx, signedKey, magnitudeKey)
    if ctx[signedKey] ~= nil then
        return number(ctx[signedKey], 0)
    end
    return -(number(ctx[magnitudeKey], 0) or 0)
end

local function benefit(value)
    return math.max(0, -(number(value, 0) or 0))
end

local function harm(value)
    return math.max(0, number(value, 0) or 0)
end

local function diminishingUnits(value, scale, cap)
    value = math.max(0, number(value, 0) or 0)
    scale = math.max(0.01, number(scale, 1) or 1)
    cap = math.max(0, number(cap, 0) or 0)
    return math.min(cap, math.sqrt(value / scale))
end

local function countEvolvedRecipes(ctx)
    local text = tostring(ctx.evolvedRecipe or "")
    if text == "" then
        text = tostring(ctx.evolvedRecipeName or "")
    end
    local count = 0
    for _ in string.gmatch(text, "[^;,]+") do
        count = count + 1
    end
    return count
end

local function roleMultiplier(ctx, details, c)
    local multiplier = 1.0
    local role = "edible"
    local opened = isOpenedFood(ctx)
    local variantNutrition = hasVariantNutrition(ctx, details)
    local sealedVariant = not opened and variantNutrition

    local hasResolvedYield = details.yieldResolution
        and details.yieldResolution.status == "resolved"
    if ctx.isCantEat == true and not opened and not hasResolvedYield then
        if tagPresent(details, "FoodNonPerishableCanned")
            or tagPresent(details, "FoodPreserved")
            or tagPresent(details, "FoodPreservedPickled")
            or sealedVariant
        then
            -- A sealed package inherits the edible nutrition that the
            -- opened variant exposes. Only fall back to reserve pricing when
            -- the package has no trustworthy nutrition source.
            if variantNutrition then
                multiplier = 1.0
                role = "sealed_food"
            else
                multiplier = number(c.sealedReserveMultiplier,
                    DEFAULTS.sealedReserveMultiplier)
                role = "sealed_food_reserve"
            end
        else
            multiplier = number(c.ingredientMultiplier, DEFAULTS.ingredientMultiplier)
            role = "ingredient"
        end
    end
    if opened then
        role = "opened_food"
    end
    if tagPresent(details, "FoodSeed") then
        multiplier = math.min(multiplier, number(c.seedMultiplier, DEFAULTS.seedMultiplier))
        role = "seed"
    elseif tagPresent(details, "FoodPetFood") then
        multiplier = math.min(multiplier, number(c.petFoodMultiplier, DEFAULTS.petFoodMultiplier))
        role = "pet_food"
    elseif tagPresent(details, "FoodInsect") then
        multiplier = multiplier * number(c.insectMultiplier, DEFAULTS.insectMultiplier)
        role = "insect"
    elseif tagPresent(details, "FoodSpice") or ctx.isSpice == true then
        multiplier = multiplier * number(c.spiceMultiplier, DEFAULTS.spiceMultiplier)
        role = "spice"
    end

    if not opened and (tagPresent(details, "FoodPreserved")
        or tagPresent(details, "FoodPreservedPickled"))
    then
        multiplier = multiplier * number(c.preservedMultiplier, DEFAULTS.preservedMultiplier)
    elseif not opened and (tagPresent(details, "FoodNonPerishableCanned")
        or ctx.isCannedFood == true or sealedVariant)
    then
        if sealedVariant then
            -- Sealed preservation is a live market policy applied after the
            -- intrinsic food score. Keeping it out of this score lets a
            -- sandbox change reprice the catalog without rescanning items.
        else
            multiplier = multiplier * number(c.cannedMultiplier, DEFAULTS.cannedMultiplier)
        end
    elseif not opened and ctx.isPackaged == true then
        multiplier = multiplier * number(c.packagedMultiplier, DEFAULTS.packagedMultiplier)
    end

    if tagPresent(details, "FoodPerishableCandy")
        or tagPresent(details, "FoodNonPerishableCandy")
    then
        multiplier = multiplier * number(c.candyMultiplier, DEFAULTS.candyMultiplier)
        role = "candy"
    end

    return clamp(multiplier, 0.05, 1.50), role
end

local function freshnessMultiplier(ctx, c)
    if ctx.hasRuntimeFoodAge ~= true or ctx.foodAge == nil then
        return 1.0, "definition_freshness"
    end

    local age = math.max(0, number(ctx.foodAge, 0) or 0)
    local fresh = math.max(0, number(ctx.foodDaysFresh, 0) or 0)
    local rotten = math.max(0, number(ctx.foodDaysRotten, 0) or 0)

    if ctx.isRotten == true or (rotten > 0 and age >= rotten) then
        return clamp(number(c.rottenMultiplier, DEFAULTS.rottenMultiplier), 0.01, 1.0), "rotten"
    end
    if rotten <= fresh then
        return 1.0, "no_spoilage_window"
    end
    if age <= fresh then
        return 1.0, "fresh"
    end

    local progress = clamp((age - fresh) / (rotten - fresh), 0, 1)
    local floor = clamp(number(c.freshnessFloor, DEFAULTS.freshnessFloor), 0.05, 1.0)
    return 1.0 - ((1.0 - floor) * progress), "stale"
end

local function shelfLifeMultiplier(ctx, c)
    local rotten = math.max(0, number(ctx.foodDaysRotten, 0) or 0)
    local fresh = math.max(0, number(ctx.foodDaysFresh, 0) or 0)
    local horizon = math.max(fresh, rotten)
    if horizon <= 0 then
        return 1.0, "unknown_or_nonaging"
    end

    local floor = clamp(number(c.shelfLifeFloor, DEFAULTS.shelfLifeFloor), 0.50, 1.0)
    local ceiling = math.max(
        floor,
        number(c.shelfLifeCeiling, DEFAULTS.shelfLifeCeiling)
    )
    local scale = math.max(1.0, number(c.shelfLifeDaysScale, DEFAULTS.shelfLifeDaysScale))
    local progress = clamp(math.sqrt(horizon / scale), 0, 1)
    return floor + ((ceiling - floor) * progress), "static_horizon"
end

local function moodMultiplier(ctx, c)
    local unhappy = signedValue(ctx, "unhappyChange", "unhappy")
    local boredom = signedValue(ctx, "boredomChange", "boredom")
    local stress = signedValue(ctx, "stressChange", "stress")
    local benefitValue = benefit(unhappy) + benefit(boredom) + benefit(stress)
    local harmValue = harm(unhappy) + harm(boredom) + harm(stress)
    local multiplier = 1.0
        + (benefitValue * number(c.moodBenefitWeight, DEFAULTS.moodBenefitWeight))
        - (harmValue * number(c.moodPenaltyWeight, DEFAULTS.moodPenaltyWeight))
    return clamp(
        multiplier,
        number(c.moodFloor, DEFAULTS.moodFloor),
        number(c.moodCeiling, DEFAULTS.moodCeiling)
    ), benefitValue, harmValue
end

local function bulkMultiplier(ctx, rationUnits, c)
    local weight = math.max(0, number(ctx.weight, 0) or 0)
    if weight <= 0 or rationUnits <= 0 then return 1.0 end
    local penalty = (weight / math.max(1.0, rationUnits))
        * number(c.weightPenalty, DEFAULTS.weightPenalty)
    return clamp(
        1.0 - penalty,
        number(c.bulkFloor, DEFAULTS.bulkFloor),
        1.0
    )
end

function FoodPricing.calculate(ctx, details)
    ctx = ctx or {}
    details = details or {}
    local c = settings()
    local yieldInfo = details.yieldResolution or YieldResolver.resolve(ctx)
    details.yieldResolution = yieldInfo
    local opened = isOpenedFood(ctx)
    local inheritedNutrition = hasVariantNutrition(ctx, details)
    details.foodState = opened and "opened"
        or inheritedNutrition and "sealed" or "fresh"

    if FoodVariantEvidence and type(FoodVariantEvidence.apply) == "function"
        and MarketSense.PropertyReader
        and type(MarketSense.PropertyReader.buildContext) == "function"
    then
        FoodVariantEvidence.apply(ctx, buildVariantContext, yieldInfo)
    end

    -- Variant evidence may be discovered by the call above, so refresh the
    -- cached state after that enrichment rather than relying on an earlier
    -- incomplete probe.
    opened = isOpenedFood(ctx)
    inheritedNutrition = hasVariantNutrition(ctx, details)
    details.foodState = opened and "opened"
        or inheritedNutrition and "sealed" or "fresh"

    if yieldInfo.status == "resolved" then
        local bundleMultiplier = number(c.bundleMultiplier, DEFAULTS.bundleMultiplier)
        local bundleScore, bundleHeuristic = TransformPricing.evaluate(ctx, details, {
            multiplier = bundleMultiplier,
            premium = c.bundlePremium,
            floor = c.floor,
        })
        if bundleScore ~= nil then
            bundleHeuristic.model = Utils.bundleModel(c.model)
            bundleHeuristic.status = "ready"
            bundleHeuristic.anchor = number(c.anchor, DEFAULTS.anchor)
            bundleHeuristic.reason = "Deterministic food transform valued from individualized child outputs."
            bundleHeuristic.foodCondition = opened and "opened"
                or ctx.isCantEat == true and "sealed" or "fresh"
            bundleHeuristic.foodState = details.foodState
            bundleHeuristic.foodVariantEvidence = Core.deepCopy(ctx.foodVariantEvidence)
            Utils.addYieldEvidence(bundleHeuristic, details)
            bundleHeuristic.positiveContributions = Core.deepCopy(bundleHeuristic.contributions)
            bundleHeuristic.negativeContributions = {}
            details.priceHeuristic = bundleHeuristic
            return bundleScore
        end
        yieldInfo.evaluation = "fallback"
        yieldInfo.fallbackReason = type(bundleHeuristic) == "table"
            and bundleHeuristic.reason or "bundle evaluation failed"
    end

    local hungerChange = signedValue(ctx, "hungerChange", "hunger")
    local thirstChange = signedValue(ctx, "thirstChange", "thirst")
    local calories = math.max(0, number(ctx.calories, 0) or 0)
    local proteins = math.max(0, number(ctx.proteins, 0) or 0)

    local hungerUnits = diminishingUnits(
        benefit(hungerChange), c.hungerScale, c.maxHungerUnits
    )
    local thirstUnits = diminishingUnits(
        benefit(thirstChange), c.thirstScale, c.maxThirstUnits
    )
    local calorieUnits = diminishingUnits(
        calories, c.caloriesScale, c.maxCaloriesUnits
    )
    local proteinUnits = diminishingUnits(
        proteins, number(c.proteinsScale, DEFAULTS.proteinsScale),
        number(c.maxProteinUnits, DEFAULTS.maxProteinUnits)
    )

    local rationUnits = hungerUnits * number(c.hungerWeight, DEFAULTS.hungerWeight)
        + thirstUnits * number(c.thirstWeight, DEFAULTS.thirstWeight)
        + calorieUnits * number(c.caloriesWeight, DEFAULTS.caloriesWeight)
        + proteinUnits * number(c.proteinWeight, DEFAULTS.proteinWeight)
    local roleValue, roleName = roleMultiplier(ctx, details, c)
    local isSliceableBulkProduce = ctx.isCantEat == true
        and not opened and not inheritedNutrition
        and (benefit(hungerChange) >= 0.30 or calories >= 500)
    local isTinyOrGross = (benefit(hungerChange) <= 0.06 and calories < 55)
        or signedValue(ctx, "unhappyChange", "unhappy") > 0
        or roleName == "insect" or roleName == "pet_food"
    if isSliceableBulkProduce then
        rationUnits = math.max(0.25, rationUnits * 0.85)
        roleValue = math.max(roleValue, 0.85)
        roleName = "bulk_produce"
    elseif ctx.isCantEat == true and not opened and not inheritedNutrition then
        local recipes = countEvolvedRecipes(ctx)
        rationUnits = number(c.minimumRationUnits, DEFAULTS.minimumRationUnits)
            + math.min(4, recipes) * 0.05
    elseif isTinyOrGross then
        rationUnits = math.max(0.04, rationUnits)
    else
        rationUnits = math.max(
            number(c.minimumRationUnits, DEFAULTS.minimumRationUnits),
            rationUnits
        )
    end

    local mood, moodBenefit, moodHarm = moodMultiplier(ctx, c)
    local shelfLife, shelfLifeState = shelfLifeMultiplier(ctx, c)
    local freshness, freshnessState = freshnessMultiplier(ctx, c)
    local bulk = bulkMultiplier(ctx, rationUnits, c)
    local preparation = 1.0
    if ctx.isBurnt == true then
        preparation = clamp(number(c.burntMultiplier, DEFAULTS.burntMultiplier), 0.05, 1.0)
    elseif ctx.isCooked == true then
        preparation = clamp(number(c.cookedMultiplier, DEFAULTS.cookedMultiplier), 0.05, 1.50)
    elseif ctx.isDangerousUncooked == true and ctx.hasRuntimeFoodState == true then
        preparation = clamp(number(c.uncookedMultiplier, DEFAULTS.uncookedMultiplier), 0.05, 1.0)
    end

    local harmfulChange = harm(hungerChange) + harm(thirstChange)
    local harmfulChangeMult = clamp(
        1.0 - (harmfulChange * number(c.harmfulChangeMultiplier, DEFAULTS.harmfulChangeMultiplier)),
        number(c.harmfulChangeFloor, DEFAULTS.harmfulChangeFloor),
        1.0
    )
    if ctx.isPoison == true or ctx.isDung == true then
        harmfulChangeMult = math.min(harmfulChangeMult, 0.15)
    end

    local anchor = math.max(0, number(c.anchor, DEFAULTS.anchor) or DEFAULTS.anchor)
    local score = anchor * rationUnits * roleValue * mood * shelfLife * freshness * bulk
        * preparation * harmfulChangeMult
    local floor = math.max(0, number(c.floor, DEFAULTS.floor) or DEFAULTS.floor)
    score = math.max(floor, score)

    local heuristic = {
        model = tostring(c.model or DEFAULTS.model),
        status = "ready",
        reason = "Food value combines nutrition, mood, role, freshness, shelf life, preparation, and bulk.",
        anchor = anchor,
        role = roleName,
        rationUnits = rationUnits,
        hungerChange = hungerChange,
        thirstChange = thirstChange,
        hungerUnits = hungerUnits,
        thirstUnits = thirstUnits,
        calorieUnits = calorieUnits,
        calories = calories,
        carbohydrates = math.max(0, number(ctx.carbohydrates, 0) or 0),
        lipids = math.max(0, number(ctx.lipids, 0) or 0),
        proteins = math.max(0, number(ctx.proteins, 0) or 0),
        foodVariantEvidence = Core.deepCopy(ctx.foodVariantEvidence),
        moodMultiplier = mood,
        moodBenefit = moodBenefit,
        moodHarm = moodHarm,
        roleMultiplier = roleValue,
        foodState = details.foodState,
        foodCondition = opened and "opened" or (ctx.isCantEat == true and "sealed" or "fresh"),
        shelfLifeMultiplier = shelfLife,
        shelfLifeState = shelfLifeState,
        freshnessMultiplier = freshness,
        freshnessState = freshnessState,
        bulkMultiplier = bulk,
        preparationMultiplier = preparation,
        harmfulChangeMultiplier = harmfulChangeMult,
        yieldResolution = Core.deepCopy(yieldInfo),
        hasRuntimeFoodAge = ctx.hasRuntimeFoodAge == true,
        foodAge = ctx.foodAge,
        foodDaysFresh = ctx.foodDaysFresh,
        foodDaysRotten = ctx.foodDaysRotten,
        isRotten = ctx.isRotten == true,
        positiveContributions = {},
        negativeContributions = {},
        plannedPositiveAnchors = {
            "hunger, thirst, and calorie delivery",
            "mood relief and positive food effects",
            "shelf life and preservation stability",
            "cooked or otherwise prepared usefulness",
            "deterministic child-item yield multiplied by quantity",
        },
        plannedNegativeAnchors = {
            "stale, rotten, frozen, burnt, or harmful state",
            "weight and bulk per ration delivered",
            "ingredient, spice, seed, pet-food, or insect role multiplier",
            "negative mood and nutrition effects",
            "ambiguous or probabilistic package yield",
        },
        score = score,
    }
    Utils.addYieldEvidence(heuristic, details)
    heuristic.yieldEvaluation = yieldInfo.status == "resolved"
        and "blocked" or "not_detected"
    heuristic.yieldBlockedReason = yieldInfo.status == "resolved"
        and yieldInfo.fallbackReason or nil
    local positives, negatives = heuristic.positiveContributions, heuristic.negativeContributions
    Utils.addContribution(positives, "nutrition ration", rationUnits, rationUnits)
    Utils.addContribution(positives, "mood benefit", moodBenefit * number(c.moodBenefitWeight, 0.015), moodBenefit)
    Utils.addContribution(positives, "shelf life", math.max(0, shelfLife - 1) * 4, shelfLifeState)
    Utils.addContribution(positives, "preparation", math.max(0, preparation - 1) * 4, preparation)
    Utils.addContribution(negatives, "mood harm", moodHarm * number(c.moodPenaltyWeight, 0.020), moodHarm)
    Utils.addContribution(negatives, "bulk burden", math.max(0, 1 - bulk) * 4, ctx.weight)
    Utils.addContribution(negatives, "role discount", math.max(0, 1 - roleValue) * 5, roleName)
    Utils.addContribution(negatives, "freshness loss", math.max(0, 1 - freshness) * 8, freshnessState)
    heuristic.formula = "multiplicative_food_utility"
    details.priceHeuristic = heuristic
    return score
end

-- Applies the two food-state controls that are intentionally excluded from
-- the persisted intrinsic score. The state itself is cached; only this small
-- policy lookup runs when sandbox pricing changes.
function FoodPricing.applyPolicy(ctx, details, value, audit)
    ctx = ctx or {}
    details = details or {}
    local state = details.foodState or foodState(ctx, details)
    local c = settings()
    local multiplier = 1.0
    if state == "opened" then
        local rawPenalty = number(c.openedPenalty, DEFAULTS.openedPenalty)
        local impact = number(Config and Config.pricing and Config.pricing.conditionImpactMultiplier, 1.0)
        multiplier = 1.0 - ((1.0 - rawPenalty) * impact)
    elseif state == "sealed" then
        multiplier = number(c.sealedPreservationMultiplier,
            DEFAULTS.sealedPreservationMultiplier)
    end
    multiplier = clamp(multiplier, 0.05, 2.0)
    local before = number(value, 0)
    local after = before * multiplier
    if audit and multiplier ~= 1 then
        audit[#audit + 1] = {
            stage = "food state policy",
            before = before,
            after = after,
            state = state,
            multiplier = multiplier,
        }
    end
    details.foodState = state
    details.foodStateMultiplier = multiplier
    if type(details.priceHeuristic) == "table" then
        details.priceHeuristic.foodStateMultiplier = multiplier
    end
    return after
end

return FoodPricing
