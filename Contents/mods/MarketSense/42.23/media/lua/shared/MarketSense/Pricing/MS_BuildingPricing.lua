-- MarketSense building and placeable pricing (building_usage_v2).
-- Splits structural materials vs. infrastructure fixtures vs. decorative props.
-- Zero hardcoded item IDs.

require "MarketSense/MS_Config"
require "MarketSense/MS_Core"
require "MarketSense/Pricing/MS_PricingUtils"
require "MarketSense/Pricing/MS_TransformPricing"
local UsageGraph = require "MarketSense/Pricing/MS_UsageGraph"

MarketSense = MarketSense or {}
MarketSense.BuildingPricing = MarketSense.BuildingPricing or {}

local BuildingPricing = MarketSense.BuildingPricing
local Core = MarketSense.Core
local Utils = require "MarketSense/Pricing/MS_PricingUtils"
local TransformPricing = MarketSense.TransformPricing
local number = Utils.number

local DEFAULTS = {
    model = "building_usage_v2",
    floor = 1.0,
    conditionFloor = 0.20,
    yieldMultiplier = 0.88,
    yieldPremium = 0.0,
}

function BuildingPricing.calculate(ctx, details)
    ctx = ctx or {}
    details = details or {}
    local capabilityData = type(ctx.capabilities) == "table" and ctx.capabilities or {}
    local world = type(ctx.worldObjectEvidence) == "table" and ctx.worldObjectEvidence or {}
    local capabilities = capabilityData.capabilities or {}
    local requirements = capabilityData.requirements or {}
    local usage = details.usageStats or UsageGraph.analyze(ctx, details)
    details.usageStats = usage

    local isInfra = usage.isInfrastructure == true
    local isDeco = (not isInfra) and (usage.isDecorative == true)

    local heuristic = {
        model = DEFAULTS.model,
        status = "ready",
        subtype = details.primary or "Building",
        reason = isInfra
            and "Infrastructure fixture scored on Infrastructure Capability Index."
            or isDeco and "Decorative building prop discounted below structural materials."
            or "Structural building material scored on buildUsage, craftDemand, charges, and renewability.",
        displayCategory = ctx.displayCategory,
        itemType = ctx.itemType,
        isMoveable = ctx.isMoveable == true,
        isInfrastructure = isInfra,
        isDecorative = isDeco,
        weight = ctx.weight,
        conditionMax = ctx.conditionMax,
        condition = ctx.condition,
        conditionRatio = ctx.conditionRatio,
        capacity = ctx.capacity,
        worldEvidenceAvailable = world.available == true,
        worldObjectClass = world.objectClass,
        worldContainerCapacity = world.containerCapacity,
        capabilities = capabilities,
        requirements = requirements,
        buildUsage = usage.buildUsage,
        craftDemand = usage.craftDemand,
        charges = usage.charges,
        mSource = usage.mSource,
        positiveContributions = {},
        negativeContributions = {},
    }
    Utils.addYieldEvidence(heuristic, details)

    local transformScore, transform = TransformPricing.evaluate(ctx, details, {
        multiplier = DEFAULTS.yieldMultiplier,
        premium = DEFAULTS.yieldPremium,
        floor = DEFAULTS.floor,
    })
    if transformScore ~= nil then
        for key, value in pairs(transform) do heuristic[key] = value end
        heuristic.model = Utils.bundleModel(DEFAULTS.model)
        heuristic.status = "ready"
        heuristic.yieldEvaluation = "valued"
        heuristic.positiveContributions = Core.deepCopy(transform.contributions)
        heuristic.score = transformScore
        details.priceHeuristic = heuristic
        return transformScore
    end
    heuristic.yieldEvaluation = "blocked"
    heuristic.yieldBlockedReason = type(transform) == "table" and transform.reason or nil

    local stateFactor = Utils.runtimeStateFactor(ctx, { conditionFloor = DEFAULTS.conditionFloor })
    local score
    if isInfra then
        -- Infrastructure Capability Index (Generators, WoodStoves, Anvils, Floodlights, etc.)
        local capScore = 18.0 + (#capabilities * 7.5)
        local storageBonus = math.min(12.0, math.sqrt(math.max(0, number(world.containerCapacity, number(ctx.capacity, 0)))) * 0.9)
        local reqPenalty = math.min(6.0, #requirements * 1.2)
        score = math.max(DEFAULTS.floor, (capScore + storageBonus - reqPenalty) * stateFactor)
        heuristic.mode = "infrastructure_fixture"
    elseif isDeco then
        -- Decorative props: 0.45-0.60x structural baseline
        local base = 8.0 + math.min(6.0, #capabilities * 2.0)
        score = math.max(DEFAULTS.floor, base * 0.50 * stateFactor)
        heuristic.mode = "decorative_prop"
    else
        -- Structural building materials: (1.4*ln(1+buildUsage) + 1.0*ln(1+craftDemand)) * Charges^0.55 * M_source
        local usageTerm = 1.4 * math.log(1.0 + math.max(0, number(usage.buildUsage, 0)))
            + 1.0 * math.log(1.0 + math.max(0, number(usage.craftDemand, 0)))
        local chargesTerm = math.pow(math.max(1, number(usage.charges, 1)), 0.55)
        local capBonus = (#capabilities * 3.0) + (world.available == true and 4.0 or 0)
        local storageBonus = math.min(10.0, math.sqrt(math.max(0, number(world.containerCapacity, number(ctx.capacity, 0)))) * 0.7)
        local raw = (6.0 + (usageTerm * 4.5 * chargesTerm) + capBonus + storageBonus) * math.max(0.25, number(usage.mSource, 1.0))
        score = math.max(DEFAULTS.floor, raw * stateFactor)
        heuristic.mode = "structural_usage"
    end

    heuristic.stateFactor = stateFactor
    heuristic.score = score
    details.priceHeuristic = heuristic
    return score
end

return BuildingPricing
