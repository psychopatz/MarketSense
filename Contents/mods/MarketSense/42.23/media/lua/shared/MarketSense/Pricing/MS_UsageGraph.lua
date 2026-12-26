-- MS_UsageGraph.lua
-- Stage 1: Single-pass build-time Usage Graph Index.
-- Extracts toolReach, buildUsage, craftDemand, unlockValue, charges, bundleYield,
-- and M_source renewability factor from Build 42 CraftRecipe / ScriptItem facts.
-- Zero hardcoded item IDs; Kahlua2-safe Lua 5.1.

require "MarketSense/MS_Core"
require "MarketSense/MS_TagEvidence"
require "MarketSense/Pricing/MS_ToolRecipeDemand"

MarketSense = MarketSense or {}
MarketSense.UsageGraph = MarketSense.UsageGraph or {}

local UsageGraph = MarketSense.UsageGraph
local TagEvidence = MarketSense.TagEvidence
local ToolRecipeDemand = MarketSense.ToolRecipeDemand

local RENEWABLE_FORAGE_NEEDLES = {
    "twigs", "branch", "stone", "flint", "log", "firewood", "plank",
    "clay", "sand", "dirt", "gravel", "acorn", "berry", "mushroom",
    "grass", "straw", "reed", "pinecone", "feather", "bone", "rawhide",
    "wild", "forage", "worm", "cricket", "cockroach", "maggot",
}

local INDUSTRIAL_HARDWARE_NEEDLES = {
    "welding", "solder", "engine", "carburetor", "alternator", "sparkplug",
    "circuit", "microchip", "transistor", "capacitor", "hydraulic", "pneumatic",
    "propane", "gasoline", "diesel", "sheetmetal", "steelbar", "steelplate",
    "copperpipe", "wiring", "cable", "battery", "generator", "compressor",
    "ballbearing", "gear", "valve", "gasket", "muffler", "suspension",
}

local FUNCTIONAL_BUILD_NEEDLES = {
    "plank", "log", "nails", "screws", "bolts", "hinge", "doorknob",
    "sheetmetal", "metalbar", "metalpipe", "weldingrod", "concrete",
    "plaster", "brick", "mortar", "glasspanel", "wire", "barbedwire",
    "sandbag", "gravelbag", "tarp", "rope", "hinges", "padlock",
}

local DECORATIVE_BUILD_NEEDLES = {
    "paint", "wallpaper", "trim", "molding", "carpet", "rug", "curtain",
    "poster", "painting", "plaque", "ornament", "trophy", "statue",
    "flowerpot", "vase", "pictureframe", "sign", "neon", "deco",
}

local INFRASTRUCTURE_NEEDLES = {
    "generator", "woodstove", "antiqueoven", "anvil", "propanegrill",
    "bbq", "floodlight", "rainbarrel", "watercollector", "concretemixer",
    "forge", "kiln", "furnace", "welder", "workbench", "lathe", "mill",
    "solarpanel", "windturbine", "washingmachine", "dryer", "fridge",
    "freezer", "oven", "microwave", "composter",
}

local function textMatchesAny(ctx, needles)
    if not ctx then return false end
    local idL = tostring(ctx.idLower or "")
    local nameL = tostring(ctx.displayNameLower or "")
    for i = 1, #needles do
        local n = needles[i]
        if string.find(idL, n, 1, true) or string.find(nameL, n, 1, true) then
            return true
        end
    end
    return false
end

local function hasTag(tags, target)
    for i = 1, #(tags or {}) do
        if tags[i] == target then return true end
    end
    return false
end

-- Computes renewability multiplier M_source:
-- Trivially renewable forage/logs/stones: 0.28 - 0.45x
-- Processed / handcrafted / forged: 0.80 - 1.05x
-- Non-renewable industrial hardware: 1.05 - 1.30x
function UsageGraph.computeSourceFactor(ctx, details)
    local tags = details and details.tags or {}
    if ctx and ctx.canBeForaged == true and ctx.canSpawnAsLoot ~= true then
        return 0.32
    end
    if textMatchesAny(ctx, RENEWABLE_FORAGE_NEEDLES) then
        if hasTag(tags, "Craft.Improvised") or (ctx and ctx.canBeForaged == true) then
            return 0.35
        end
        return 0.45
    end
    if textMatchesAny(ctx, INDUSTRIAL_HARDWARE_NEEDLES) then
        return 1.20
    end
    if hasTag(tags, "Craft.Forged") then
        return 0.95
    end
    if hasTag(tags, "Craft.Handcrafted") then
        return 0.82
    end
    if hasTag(tags, "Craft.Improvised") then
        return 0.40
    end
    return 1.00
end

function UsageGraph.isInfrastructureFixture(ctx, details)
    local cat = tostring(details and details.category or "")
    local idL = tostring((ctx and ctx.idLower) or (details and (details.typeName or details.fullType)) or "")
    idL = string.lower(idL)
    if string.find(idL, "forged", 1, true) ~= nil
        or string.find(idL, "hairdryer", 1, true) ~= nil
        or string.find(idL, "stoneanvil", 1, true) ~= nil
    then
        return false
    end
    if cat == "Building" then
        for i = 1, #INFRASTRUCTURE_NEEDLES do
            if string.find(idL, INFRASTRUCTURE_NEEDLES[i], 1, true) ~= nil then
                return true
            end
        end
        return textMatchesAny(ctx, INFRASTRUCTURE_NEEDLES)
    end
    if cat == "Electronics" then
        return string.find(idL, "generator", 1, true) ~= nil
            or string.find(idL, "solarpanel", 1, true) ~= nil
            or string.find(idL, "windturbine", 1, true) ~= nil
            or string.find(idL, "fridge", 1, true) ~= nil
            or string.find(idL, "freezer", 1, true) ~= nil
            or string.find(idL, "oven", 1, true) ~= nil
            or string.find(idL, "washer", 1, true) ~= nil
            or string.find(idL, "dishwasher", 1, true) ~= nil
    end
    if cat == "Tool" then
        return string.find(idL, "anvil", 1, true) ~= nil
    end
    return false
end

function UsageGraph.isDecorativeProp(ctx, details)
    local tags = details and details.tags or {}
    if hasTag(tags, "Trade.Novelty") then return true end
    return textMatchesAny(ctx, DECORATIVE_BUILD_NEEDLES)
end

-- Compute single-item usage profile (O(1) lookup against ToolRecipeDemand index).
function UsageGraph.analyze(ctx, details)
    ctx = ctx or {}
    details = details or {}

    local toolReach = 0
    local craftDemand = 0
    if ToolRecipeDemand and type(ToolRecipeDemand.forContext) == "function" then
        local demand = ToolRecipeDemand.forContext(ctx)
        if type(demand) == "table" then
            toolReach = tonumber(demand.keptCount or demand.recipeCount or 0) or 0
            craftDemand = tonumber(demand.consumedCount or demand.recipeDemandScore or 0) or 0
            local skillBonus = 1.0 + 0.35 * math.max(0, tonumber(demand.maxSkillLevel or 0) or 0)
            toolReach = toolReach * skillBonus
        end
    end

    local buildUsage = 0
    if textMatchesAny(ctx, FUNCTIONAL_BUILD_NEEDLES) then
        buildUsage = math.max(craftDemand, 6.0)
    elseif textMatchesAny(ctx, DECORATIVE_BUILD_NEEDLES) then
        buildUsage = 0.5
    end

    local learnedCount = type(ctx.learnedRecipes) == "table" and #ctx.learnedRecipes or 0
    local maxLvl = math.max(0, tonumber(ctx.maxLevelTrained) or 0)
    local unlockValue = learnedCount * (1.0 + 0.35 * math.max(1, maxLvl))
    if tostring(ctx.skillTrained or "") ~= "" then
        unlockValue = unlockValue + math.max(1, maxLvl) * 2.5
    end

    local useDelta = tonumber(ctx.useDelta) or 0
    local charges = 1
    if useDelta > 0 and useDelta < 1 then
        charges = math.min(100, math.floor((1.0 / useDelta) + 0.5))
    elseif (tonumber(ctx.maxUses) or 0) > 1 then
        charges = math.min(100, math.floor(tonumber(ctx.maxUses) or 1))
    end

    local bundleYield = 1
    local yr = details.yieldResolution
    if type(yr) == "table" and tostring(yr.status or "") == "resolved"
        and type(yr.outputs) == "table" and #yr.outputs == 1
    then
        bundleYield = math.max(1, tonumber(yr.outputs[1].quantity) or 1)
    end

    local mSource = UsageGraph.computeSourceFactor(ctx, details)

    return {
        toolReach = toolReach,
        buildUsage = buildUsage,
        craftDemand = craftDemand,
        unlockValue = unlockValue,
        charges = charges,
        bundleYield = bundleYield,
        mSource = mSource,
        isInfrastructure = UsageGraph.isInfrastructureFixture(ctx, details),
        isDecorative = UsageGraph.isDecorativeProp(ctx, details),
    }
end

return UsageGraph
