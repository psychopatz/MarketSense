require "MarketSense/MS_Config"
require "MarketSense/Pricing/MS_LiquidPricing"
require "MarketSense/Pricing/MS_ResourcePricing"
require "MarketSense/Pricing/MS_MiscPricing"
require "MarketSense/Pricing/MS_FoodPricing"
require "MarketSense/Pricing/MS_ContainerPricing"
require "MarketSense/Pricing/MS_ElectronicsPricing"
require "MarketSense/Pricing/MS_MedicalPricing"
require "MarketSense/Pricing/MS_BuildingPricing"
require "MarketSense/Pricing/MS_WeaponPricing"
require "MarketSense/Pricing/MS_LiteraturePricing"
require "MarketSense/Pricing/MS_ClothingPricing"
require "MarketSense/Pricing/MS_ToolRecipeDemand"
require "MarketSense/Pricing/MS_ToolPricing"
require "MarketSense/MS_Core"
require "MarketSense/Pricing/MS_PricingUtils"
require "MarketSense/Pricing/MS_PricingRegistry"
local UsageGraph = require "MarketSense/Pricing/MS_UsageGraph"

MarketSense = MarketSense or {}
MarketSense.Pricing = MarketSense.Pricing or {}

local Pricing = MarketSense.Pricing
local Config = MarketSense.ItemRuntimeConfig
local Utils = require "MarketSense/Pricing/MS_PricingUtils"
local CATEGORY_BASE_SCORES = Utils.CATEGORY_BASE_SCORES
local isFoodCategory = Utils.isFoodCategory

local BUILTIN_PRICERS = {
    Liquid = MarketSense.LiquidPricing,
    Resource = MarketSense.ResourcePricing,
    Food = MarketSense.FoodPricing,
    Container = MarketSense.ContainerPricing,
    Electronics = MarketSense.ElectronicsPricing,
    Medical = MarketSense.MedicalPricing,
    Building = MarketSense.BuildingPricing,
    Weapon = MarketSense.WeaponPricing,
    Literature = MarketSense.LiteraturePricing,
    Clothing = MarketSense.ClothingPricing,
    Tool = MarketSense.ToolPricing,
    Misc = MarketSense.MiscPricing,
}

for cat, mod in pairs(BUILTIN_PRICERS) do
    if type(mod) == "table" and type(mod.calculate) == "function" then
        Pricing.RegisterCategory(cat, {
            calculate = mod.calculate,
            assignHeuristic = (cat == "Misc"),
        }, { owner = "MarketSense" })
    end
end

function Pricing.calculateRawScore(ctx, details)
    ctx = ctx or {}
    details = details or {}
    details.usageStats = details.usageStats or UsageGraph.analyze(ctx, details)
    local category = details.category or "Misc"
    local cc = Config.categories and Config.categories[category] or {}
    local base = cc.base or CATEGORY_BASE_SCORES[category] or CATEGORY_BASE_SCORES.Misc
    local weightPenalty = (ctx.weight or 0) * (cc.weight_penalty or 2.4)
    local fallbackScore = base - weightPenalty

    local handlerKey = category
    if not Pricing.GetCategoryHandler(handlerKey) and isFoodCategory(category) then
        handlerKey = "Food"
    end
    local handler = Pricing.GetCategoryHandler(handlerKey)
    local score, heuristic = Pricing.EvaluateCategory(handlerKey, ctx, details, base, fallbackScore)
    if handler and handler.assignHeuristic == true and heuristic ~= nil then
        details.priceHeuristic = heuristic
    end
    if type(details.priceHeuristic) == "table" and type(details.usageStats) == "table" then
        if details.usageStats.isInfrastructure == true then
            details.priceHeuristic.isInfrastructure = true
        end
    end

    -- Apply renewability source factor to raw Resource scores so renewable forage/logs/stones
    -- stay grounded relative to industrial hardware.
    if category == "Resource" and type(details.usageStats) == "table" and details._conservedBundlePrice == nil then
        local mSource = tonumber(details.usageStats.mSource) or 1.0
        score = score * mSource
    end

    return math.max(score, Config.pricing.minPrice or 1)
end

return Pricing
