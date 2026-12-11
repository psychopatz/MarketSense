MarketSense = MarketSense or {}
MarketSense.Config = MarketSense.Config or {}

MarketSense.Log = MarketSense.Log or function(level, subsystem, message)
    if type(print) == "function" then
        print("[MarketSense][" .. tostring(level or "Info") .. "]["
            .. tostring(subsystem or "Runtime") .. "] " .. tostring(message or ""))
    end
end

local rootConfig = MarketSense.Config
rootConfig.Runtime = rootConfig.Runtime or {}

local defaults = {
    debug = false,
    server = {
        buildCatalogOnBoot = false,
        allowLazyGeneration = false,
        cacheLazyItems = true,
        verboseBootScan = false,
    },
    pricing = {
        minPrice = 1,
        -- There is intentionally no global upper bound. Crisis prices must
        -- be able to reflect scarce weapons, medicine, fuel, and bulk goods.
        economyPreset = 1,
        baseMultiplier = 1.0,
        globalPricePercent = 100,
        globalValue = 0,
        rarePremiumMultiplier = 1.0,
        rareItemPremiumPercent = 100,
        conditionImpactMultiplier = 1.0,
        usedConditionImpactPercent = 100,
        openedPenalty = 0.72,
        variationEnabled = true,
        variationStrength = 0.08,
        variationPercent = 8,
        variationSalt = 1,
        variationAbsoluteOverrides = false,
        categoryMultipliers = {
            Food = 1.0,
            Beverage = 1.0,
            Liquid = 1.0,
            Weapon = 1.0,
            Medical = 1.0,
            Tool = 1.0,
            Container = 1.0,
            Clothing = 1.0,
            Electronics = 1.0,
            Literature = 1.0,
            Resource = 1.0,
            Building = 1.0,
            Misc = 1.0,
        },
        -- These are normal-price bands, not final hard caps. Multipliers for
        -- rarity, condition, scarcity, and exceptional utility may carry an
        -- item above the configured reference maximum.
        categoryBands = {
            Food = { min = 50, max = 500, response = 55, exponent = 0.85 },
            Beverage = { min = 25, max = 350, response = 35, exponent = 0.85 },
            Liquid = { min = 15, max = 400, response = 35, exponent = 0.85 },
            Weapon = { min = 40, max = 2000, response = 55, exponent = 0.85 },
            Medical = { min = 40, max = 1200, response = 35, exponent = 0.85 },
            Tool = { min = 25, max = 1000, response = 40, exponent = 0.85 },
            -- A normal pot/bowl/bottle should occupy the lower-middle of the
            -- container band; high-capacity bags and specialized storage can
            -- still overflow the normal reference maximum.
            Container = { min = 20, max = 700, response = 80, exponent = 0.85 },
            Clothing = { min = 10, max = 500, response = 25, exponent = 0.85 },
            Electronics = { min = 25, max = 750, response = 35, exponent = 0.85 },
            Literature = { min = 10, max = 300, response = 20, exponent = 0.85 },
            Resource = { min = 10, max = 700, response = 25, exponent = 0.85 },
            Building = { min = 20, max = 800, response = 35, exponent = 0.85 },
            Misc = { min = 5, max = 300, response = 20, exponent = 0.85 },
        },
    },
    foodPricing = {
        highCalorieThreshold = 300.0,
        highFatThreshold = 20.0,
        highProteinThreshold = 20.0,
        highCarbohydrateThreshold = 30.0,
        hydrationThreshold = 0.10,
        thirstThreshold = 0.10,
        openedPenalty = 0.72,
        sealedPreservationMultiplier = 1.20,
    },
    liquidPricing = {},
    -- Vessel value is appended after the category band and before semantic
    -- modifiers.  These are dollar contributions, not percentage controls.
    vesselPricing = {
        enabled = true,
        baseValue = 0,
        capacityValue = 1.0,
        weightPenalty = 1.0,
        openedPenalty = 1.0,
        sealedBonus = 0,
        retainedBonus = 0,
        unknownValue = 1,
    },
    resourcePricing = {},
    miscPricing = {},
    weaponPricing = {},
    literaturePricing = {},
    clothingPricing = {
        summerMaxInsulation = 0.25,
        summerMaxWindResistance = 0.25,
        winterMinInsulation = 0.75,
        winterMinWindResistance = 0.75,
        rainMinWaterResistance = 0.50,
    },
    containerPricing = {},
    electronicsPricing = {},
    medicalPricing = {},
    buildingPricing = {},
    toolPricing = {},
    stock = {
        ultralightMax = 50,
        lightMax = 25,
        smallMax = 15,
        mediumMax = 10,
        heavyMax = 5,
        massiveMax = 2,
        maxCap = 100,
        defaultMinRatio = 0.20,
    }
}

local runtime = rootConfig.Runtime

local function mergeDefaults(target, source)
    for key, value in pairs(source) do
        if type(value) == "table" then
            target[key] = target[key] or {}
            mergeDefaults(target[key], value)
        elseif target[key] == nil then
            target[key] = value
        end
    end
end

mergeDefaults(runtime, defaults)

-- Clear the old hard-cap default if this file is hot-reloaded in a live
-- session. An upper bound is not part of the MarketSense price model.
runtime.pricing.maxPrice = nil

local function getSandboxVarsTable()
    if SandboxVars and type(SandboxVars.MarketSense) == "table" then
        return SandboxVars.MarketSense
    end
    return nil
end

function MarketSense.Config.reloadExported()
    -- Pricing defaults live in the Lua pricing modules and the static
    -- modifier data module. The generated pricing table is retained for
    -- audit/export tooling only; it must not become a runtime dependency or
    -- silently override the source-of-truth defaults after a cache refresh.
    return false
end

local ECONOMY_PRESETS = {
    [1] = { name = "Standard", price = 1.00, stock = 1.00, rare = 1.00, condition = 1.00 },
    [2] = { name = "Abundant", price = 0.65, stock = 1.40, rare = 0.75, condition = 0.80 },
    [3] = { name = "Harsh",    price = 1.50, stock = 0.65, rare = 1.40, condition = 1.20 },
    [4] = { name = "Custom",   price = 1.00, stock = 1.00, rare = 1.00, condition = 1.00 },
}

local CATEGORY_PRICE_OPTIONS = {
    { category = "Food",        option = "CategoryFoodPricePercent" },
    { category = "Beverage",    option = "CategoryBeveragePricePercent" },
    { category = "Liquid",      option = "CategoryLiquidPricePercent" },
    { category = "Medical",     option = "CategoryMedicalPricePercent" },
    { category = "Weapon",      option = "CategoryWeaponPricePercent" },
    { category = "Tool",        option = "CategoryToolPricePercent" },
    { category = "Clothing",    option = "CategoryClothingPricePercent" },
    { category = "Container",   option = "CategoryContainerPricePercent" },
    { category = "Electronics", option = "CategoryElectronicsPricePercent" },
    { category = "Literature",  option = "CategoryLiteraturePricePercent" },
    { category = "Resource",    option = "CategoryResourcePricePercent" },
    { category = "Building",    option = "CategoryBuildingPricePercent" },
    { category = "Misc",        option = "CategoryMiscPricePercent" },
}

local function clampInt(value, minimum, maximum, fallback)
    local num = tonumber(value)
    if num == nil then return fallback end
    num = math.floor(num)
    if num < minimum then return minimum end
    if num > maximum then return maximum end
    return num
end

function MarketSense.Config.applySandboxOptions()
    local vars = getSandboxVarsTable()
    runtime.sandboxVars = vars

    local presetId = clampInt(vars and vars.EconomyPreset, 1, 4, 1)
    local preset = ECONOMY_PRESETS[presetId] or ECONOMY_PRESETS[1]
    runtime.pricing.economyPreset = presetId

    local globalPricePct = clampInt(vars and vars.GlobalPricePercent, 10, 500, 100)
    runtime.pricing.globalPricePercent = globalPricePct
    runtime.pricing.baseMultiplier = preset.price * (globalPricePct / 100.0)
    runtime.pricing.globalValue = 0

    local globalStockPct = clampInt(vars and vars.GlobalStockPercent, 10, 500, 100)
    runtime.stock.globalStockPercent = globalStockPct
    runtime.stock.globalMultiplier = preset.stock * (globalStockPct / 100.0)

    local rarePct = clampInt(vars and vars.RareItemPremiumPercent, 0, 300, 100)
    runtime.pricing.rareItemPremiumPercent = rarePct
    runtime.pricing.rarePremiumMultiplier = preset.rare * (rarePct / 100.0)

    local condPct = clampInt(vars and vars.UsedConditionImpactPercent, 0, 200, 100)
    runtime.pricing.usedConditionImpactPercent = condPct
    runtime.pricing.conditionImpactMultiplier = preset.condition * (condPct / 100.0)

    local varPct = clampInt(vars and vars.PriceVariationPercent, 0, 30, 8)
    runtime.pricing.variationPercent = varPct
    runtime.pricing.variationStrength = varPct / 100.0
    runtime.pricing.variationEnabled = varPct > 0
    runtime.pricing.variationSalt = clampInt(vars and vars.PriceVariationSeed, 1, 9999, 1)

    local catMults = runtime.pricing.categoryMultipliers or {}
    for i = 1, #CATEGORY_PRICE_OPTIONS do
        local spec = CATEGORY_PRICE_OPTIONS[i]
        local pct = clampInt(vars and vars[spec.option], 10, 500, 100)
        catMults[spec.category] = pct / 100.0
    end
    runtime.pricing.categoryMultipliers = catMults
    runtime.stock.categoryMultipliers = nil

    runtime.pricingRevision = (tonumber(runtime.pricingRevision) or 0) + 1
end

-- Stock tag multipliers are governed by internal HeuristicsDB rules and
-- GlobalStockPercent (no per-tag sandbox sprawl).
function runtime.getSandboxTagMultiplier(mode, _tags)
    if mode ~= "Stock" then return 0 end
    return 1.0
end

MarketSense.Config.reloadExported()
MarketSense.Config.applySandboxOptions()

MarketSense.ItemRuntimeConfig = runtime
function MarketSense.IsItemRuntimeDebugEnabled()
    return MarketSense.ItemRuntimeConfig
        and MarketSense.ItemRuntimeConfig.debug == true
end

return runtime
