-- MarketSense weapon pricing (weapon_melee_v3 & weapon_ranged_v3).
-- Zero hardcoded weapon or caliber names; purely driven by Build 42 combat stats,
-- FireMode/Feed facets, durability index, linked ammo tier, and recipe demand.

require "MarketSense/MS_Config"
require "MarketSense/MS_Core"
require "MarketSense/Pricing/MS_PricingUtils"
require "MarketSense/Pricing/MS_ToolPricing"
require "MarketSense/Pricing/MS_TransformPricing"

MarketSense = MarketSense or {}
MarketSense.WeaponPricing = MarketSense.WeaponPricing or {}

local WeaponPricing = MarketSense.WeaponPricing
local Config = MarketSense.ItemRuntimeConfig
local Core = MarketSense.Core
local Utils = require "MarketSense/Pricing/MS_PricingUtils"
local ToolPricing = MarketSense.ToolPricing
local TransformPricing = MarketSense.TransformPricing
local number = Utils.number

local DEFAULTS = {
    model = "weapon_melee_v3",
    rangedModel = "weapon_ranged_v3",
    ammoModel = "weapon_ammo_v3",
    partModel = "weapon_part_v3",
    floor = 1.0,
    conditionFloor = 0.15,
    yieldMultiplier = 0.88,
    yieldPremium = 0.0,
}

local function hasTag(tags, target)
    for i = 1, #(tags or {}) do
        if tags[i] == target then return true end
    end
    return false
end

-- Auto-infer ammo tier from linked ammoType weight/stats (zero hardcoded caliber names)
local function inferAmmoTierBonus(ctx)
    local ammoType = tostring(ctx and ctx.ammoType or "")
    if ammoType == "" then return 0 end
    local sm = type(getScriptManager) == "function" and getScriptManager() or nil
    if not sm or type(sm.FindItem) ~= "function" then return 2.0 end
    local ammoItem = sm:FindItem(ammoType)
    if not ammoItem then return 2.0 end
    local w = Core.safeNumber(ammoItem, { "getActualWeight", "getWeight" }, 0.02)
    -- Heavier cartridges (rifle/shotgun/.50) naturally weigh more per round than .22/9mm
    return math.min(18.0, math.max(1.0, w * 180.0))
end

local function scoreMelee(ctx, details, demand, demandContribution)
    local minDmg = math.max(0, number(ctx.minDamage, 0))
    local maxDmg = math.max(minDmg, number(ctx.maxDamage, 0))
    local avgDmg = (minDmg + maxDmg) * 0.5
    local reach = math.max(0.6, number(ctx.maxRange, 1.0))
    local maxHit = math.max(1, number(ctx.maxHit, 1))
    local critFactor = 1.0 + math.min(0.6, (maxHit - 1) * 0.18)
    local weight = math.max(0.2, number(ctx.weight, 1.0))
    local weightPenalty = 0.75 + math.min(1.6, weight * 0.16)
    local twoHandMod = ctx.isTwoHandWeapon == true and 1.12 or 1.0
    local swingMod = 1.0 + math.min(0.5, math.max(0, number(ctx.aimingTime, 0)) * 0.005)

    local condMax = math.max(1, number(ctx.conditionMax, 10))
    local lowerChance = math.max(1, number(ctx.conditionLowerChance, 10))
    local durabilityIndex = math.log(1.0 + condMax * lowerChance) / math.log(101.0)
    durabilityIndex = math.max(0.45, math.min(2.2, durabilityIndex))

    local dpsCore = ((avgDmg * critFactor * math.pow(reach, 0.7)) / (weightPenalty * twoHandMod * swingMod))
    local baseFloor = 10.0
    local isLowDamageUtensil = false
    local demandBonus = math.min(20.0, math.max(0, demandContribution) * 2.0)
    if avgDmg > 0 and avgDmg <= 0.55 and not hasTag(details.tags or {}, "Theme.Toolcraft") then
        local nonCombatScale = math.pow(math.max(0.05, avgDmg / 0.55), 1.6)
        dpsCore = dpsCore * nonCombatScale
        baseFloor = 2.0
        demandBonus = 0.0
        isLowDamageUtensil = true
    end
    local raw = baseFloor + (dpsCore * 20.0 * durabilityIndex) + demandBonus
    local stateFactor = Utils.runtimeStateFactor(ctx, { conditionFloor = DEFAULTS.conditionFloor })
    return math.max(DEFAULTS.floor, raw * stateFactor), {
        avgDamage = avgDmg,
        durabilityIndex = durabilityIndex,
        dpsCore = dpsCore,
        stateFactor = stateFactor,
        isLowDamageUtensil = isLowDamageUtensil,
    }
end

local function scoreRanged(ctx, details)
    local tags = details.tags or {}
    local fireModeScore = 10.0
    if hasTag(tags, "FireMode.Auto") then
        fireModeScore = 36.0
    elseif hasTag(tags, "FireMode.SemiAuto") then
        fireModeScore = 24.0
    elseif hasTag(tags, "FireMode.Manual") then
        fireModeScore = 15.0
    elseif hasTag(tags, "FireMode.Single") then
        fireModeScore = 8.0
    end

    local feedScore = hasTag(tags, "Feed.DetachableMag") and 14.0 or 5.0
    local minDmg = math.max(0, number(ctx.minDamage, 0))
    local maxDmg = math.max(minDmg, number(ctx.maxDamage, 0))
    local avgDmg = (minDmg + maxDmg) * 0.5
    local maxRange = math.max(1.0, number(ctx.maxRange, 6.0))
    local hitChance = math.max(0, number(ctx.hitChance, 25))
    local aimPenalty = math.min(10.0, math.max(0, number(ctx.aimingTime, 0)) * 0.12)
    local ammoTier = inferAmmoTierBonus(ctx)

    local ballistics = (avgDmg * 10.0) + (math.sqrt(maxRange) * 3.8) + (hitChance * 0.12) + ammoTier - aimPenalty
    local raw = fireModeScore + feedScore + math.max(2.0, ballistics)
    local stateFactor = Utils.runtimeStateFactor(ctx, { conditionFloor = DEFAULTS.conditionFloor })
    return math.max(DEFAULTS.floor, raw * stateFactor), {
        avgDamage = avgDmg,
        fireModeScore = fireModeScore,
        feedScore = feedScore,
        ammoTier = ammoTier,
        stateFactor = stateFactor,
    }
end

local function scoreAmmo(ctx)
    local w = math.max(0.005, number(ctx.weight, 0.02))
    local raw = 4.0 + math.min(28.0, w * 320.0)
    return math.max(1.0, raw), { weight = w }
end

local function scoreWeaponPart(ctx)
    local w = math.max(0.05, number(ctx.weight, 0.3))
    local raw = 14.0 + math.min(22.0, (1.0 / math.max(0.15, w)) * 3.0)
    return math.max(2.0, raw), { weight = w }
end

function WeaponPricing.calculate(ctx, details)
    ctx = ctx or {}
    details = details or {}
    local evidence = details.weaponEvidence or {}
    local primary = tostring(details.primary or "Weapon")
    local tags = details.tags or {}

    local isAmmo = string.sub(primary, 1, 4) == "Ammo"
    local isPart = primary == "WeaponPart" or evidence.mechanicalClass == "WeaponPart"
    local isRanged = (not isAmmo and not isPart) and (
        string.find(primary, "Firearm", 1, true) ~= nil
        or evidence.mechanicalClass == "Firearm"
        or hasTag(tags, "FireMode.Single")
        or hasTag(tags, "FireMode.Manual")
        or hasTag(tags, "FireMode.SemiAuto")
        or hasTag(tags, "FireMode.Auto")
    )

    local demand, demandContribution = ToolPricing.recipeEvidence(ctx)
    demandContribution = math.min(25.0, number(demandContribution, 0))

    local modelName = isAmmo and DEFAULTS.ammoModel
        or isPart and DEFAULTS.partModel
        or isRanged and DEFAULTS.rangedModel
        or DEFAULTS.model

    local heuristic = {
        model = modelName,
        status = "ready",
        reason = isRanged
            and "Ranged weapon value combines FireMode, Feed, ballistics, and linked ammo tier."
            or "Melee weapon value combines normalized DPS, reach, durability index, and recipe demand.",
        subtype = primary,
        mechanicalClass = evidence.mechanicalClass or primary,
        mechanicalFamily = evidence.mechanicalFamily,
        marketRole = evidence.marketRole,
        conditionMax = ctx.conditionMax,
        condition = ctx.condition,
        conditionRatio = ctx.conditionRatio,
        twoHanded = ctx.isTwoHandWeapon == true,
        recipeDemand = demand,
        recipeDemandScore = demand.recipeDemandScore,
        recipeContribution = demandContribution,
        isAmmo = isAmmo,
        isRanged = isRanged,
        minDamage = ctx.minDamage,
        maxDamage = ctx.maxDamage,
        maxRange = ctx.maxRange,
        maxHit = ctx.maxHit,
        hitChance = ctx.hitChance,
        ammoType = ctx.ammoType,
        aimingTime = ctx.aimingTime,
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
        heuristic.model = Utils.bundleModel(modelName)
        heuristic.status = "ready"
        heuristic.yieldEvaluation = "valued"
        heuristic.positiveContributions = Core.deepCopy(transform.contributions)
        heuristic.score = transformScore
        details.priceHeuristic = heuristic
        return transformScore
    end
    heuristic.yieldEvaluation = "blocked"
    heuristic.yieldBlockedReason = type(transform) == "table" and transform.reason or nil

    local score, extra
    if isAmmo then
        score, extra = scoreAmmo(ctx)
    elseif isPart then
        score, extra = scoreWeaponPart(ctx)
    elseif isRanged then
        score, extra = scoreRanged(ctx, details)
    else
        score, extra = scoreMelee(ctx, details, demand, demandContribution)
    end

    for k, v in pairs(extra or {}) do
        heuristic[k] = v
    end
    heuristic.score = score
    details.priceHeuristic = heuristic
    return score
end

return WeaponPricing
