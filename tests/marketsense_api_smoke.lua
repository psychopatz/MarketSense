local T = require "tests/support/test"
T.addPackagePaths()

_G.unpack = _G.unpack or table.unpack

-- The real runtime cache uses PZ 42.23+ ModStorage. Keep the standalone API
-- fixture explicit about the empty-cache contract instead of relying on a
-- production-only global.
_G.getModStorage = function()
    return {
        reader = function() return nil end,
        writer = function()
            return {
                write = function() end,
                close = function() end,
            }
        end,
    }
end

local scriptItem = {
    fullName = "Base.DescriptionFood",
}

function scriptItem:getFullName() return self.fullName end
function scriptItem:getModuleName() return "Base" end
function scriptItem:getName() return "DescriptionFood" end
function scriptItem:getDisplayCategory() return "Food" end
function scriptItem:getItemType() return "Food" end
function scriptItem:getDisplayName() return "Generic Item" end
function scriptItem:getTooltip() return "Canned preserved bean meal" end
function scriptItem:getFoodType() return "" end
function scriptItem:getHungerChange() return -0.2 end
function scriptItem:getCalories() return 250 end
function scriptItem:getDaysFresh() return 20 end
function scriptItem:getDaysTotallyRotten() return 40 end
function scriptItem:getActualWeight() return 3 end
function scriptItem:getConditionMax() return 10 end
function scriptItem:getLevelSkillTrained() return 3 end

local inventoryItem = {}
function inventoryItem:getDescription() return "Canned preserved bean meal" end
function inventoryItem:getActualWeight() return 0.5 end
function inventoryItem:getCount() return 6 end
function inventoryItem:getCalories() return 180 end
function inventoryItem:getConditionMax() return 99 end
function inventoryItem:getAge() return 30 end
function inventoryItem:isRotten() return false end
function inventoryItem:isFrozen() return false end
function inventoryItem:isCooked() return false end
function inventoryItem:isBurnt() return false end
function inventoryItem:getHeat() return 0 end
function inventoryItem:isCannedFood() return true end
function inventoryItem:Remove() end

local beverageCategory = "Beverage"
local liquidCategory = "Liquid"
local fluidCategoryList = {}
function fluidCategoryList:size() return 2 end
function fluidCategoryList:get(index)
    return index == 0 and beverageCategory or liquidCategory
end
_G.FluidCategory = {
    getList = function() return fluidCategoryList end,
}

local beerFluid = {}
function beerFluid:getFluidType() return "Beer" end
function beerFluid:getFluidTypeString() return "Beer" end
function beerFluid:isCategory(category)
    return category == beverageCategory or category == liquidCategory
end

local beerContainer = {}
function beerContainer:getContainerName() return "BeerCan" end
function beerContainer:getAmount() return 12 end
function beerContainer:getCapacity() return 12 end
function beerContainer:getPrimaryFluidAmount() return 12 end
function beerContainer:getFilledRatio() return 1 end
function beerContainer:getPrimaryFluid() return beerFluid end
function beerContainer:isEmpty() return false end
function beerContainer:isMixture() return false end
function inventoryItem:getFluidContainer() return beerContainer end

_G.instanceof = function(_, className)
    return className == "Food" or className == "InventoryItem"
end
_G.instanceItem = function(_) return inventoryItem end

local weaponScriptItem = {
    fullName = "Base.HarnessSpear",
}
function weaponScriptItem:getFullName() return self.fullName end
function weaponScriptItem:getModuleName() return "Base" end
function weaponScriptItem:getName() return "HarnessSpear" end
function weaponScriptItem:getDisplayCategory() return "Weapon" end
function weaponScriptItem:getItemType() return "base:weapon" end
function weaponScriptItem:getDisplayName() return "Harness Spear" end
function weaponScriptItem:getWeaponCategories() return { "base:spear", "base:improvised" } end
function weaponScriptItem:getMinDamage() return 1 end
function weaponScriptItem:getMaxDamage() return 2 end
function weaponScriptItem:getMaxRange() return 1.5 end
function weaponScriptItem:getMaxHitCount() return 2 end
function weaponScriptItem:getConditionMax() return 100 end
function weaponScriptItem:getActualWeight() return 1.2 end
function weaponScriptItem:getTooltip() return "a crafted spear" end

local scriptManager = {}
function scriptManager:FindItem(fullType)
    if fullType == scriptItem.fullName then
        return scriptItem
    end
    if fullType == "Base.HarnessSpear" then
        return weaponScriptItem
    end
end
_G.getScriptManager = function() return scriptManager end

local function weaponInstance(condition)
    local item = {}
    function item:getCondition() return condition end
    function item:getConditionMax() return 100 end
    function item:getActualWeight() return 1.2 end
    function item:Remove() end
    return item
end

local api = assert(require "MarketSense/MS_PublicAPI")
T.equal(api, MarketSense, "canonical public API is MarketSense")
-- Legacy smoke assertions compare raw heuristic values. The new seeded
-- distribution is covered separately and is disabled for those baselines.
MarketSense.ItemRuntimeConfig.pricing.variationEnabled = false
MarketSense.ItemRuntimeConfig.pricing.contrastStrength = 0
local collectionLike = {}
function collectionLike:toArray() return { "Beverage", "Liquid" } end
local collectionValues = MarketSense.Core.listFromJavaCollection(collectionLike)
T.equal(#collectionValues, 2, "Java collection adapter reads toArray values")
T.equal(collectionValues[1], "Beverage", "Java collection adapter preserves values")
local printedSet = setmetatable({}, {
    __tostring = function() return "[Beverage]" end,
})
local printedSetValues = MarketSense.Core.listFromJavaCollection(printedSet)
T.equal(#printedSetValues, 1, "Java Set adapter reads stable printed values")
T.equal(printedSetValues[1], "Beverage", "Java Set adapter preserves printed value")
MarketSense.Config.MasterList = {
    ["Base.HarnessRegistryItem"] = {
        fullType = "Base.HarnessRegistryItem",
    },
}
T.truthy(MarketSense.Config.MasterList["Base.HarnessRegistryItem"],
    "MarketSense owns the canonical master list")
T.truthy(api.GetPriceDetails(scriptItem.fullName),
    "MarketSense evaluator works as a standalone mod")
local debugDetails = assert(MarketSense.DebugItem(scriptItem.fullName, true))
local debugStatsAfterFirst = MarketSense.RuntimeCache.getStats()
T.truthy(debugDetails.audit, "debug inspection includes an audit")
T.truthy(MarketSense.DebugItem(scriptItem.fullName, true),
    "cached debug inspection remains available")
local debugStatsAfterSecond = MarketSense.RuntimeCache.getStats()
T.equal(debugStatsAfterSecond.evaluations, debugStatsAfterFirst.evaluations,
    "debug inspection reuses the shared detail cache")
local propertyReader = assert(MarketSense.PropertyReader)
local registry = assert(MarketSense.ItemsRegistry)

T.truthy(api.ApplyRuntimeRule({
    overridesById = {
        [scriptItem.fullName] = {
            price = 77,
            tags = { "FoodNonPerishableCanned" },
            stock = { min = 2, max = 4 },
        },
    },
}), "fresh public runtime-rule API")
T.equal(api.GetRuntimeRules().overridesById[scriptItem.fullName].price, 77,
    "public runtime-rule API applies exact price override")
T.truthy(api.ApplyRuntimeRule({
    blacklist = { "Base.HarnessBlocked" },
    whitelist = { "Base.HarnessWhitelistWins" },
}), "public blacklist and whitelist API")
T.truthy(MarketSense.RuntimeRules.isBlacklisted("Base.HarnessBlocked"),
    "blacklist blocks an exact item")
T.falsy(MarketSense.RuntimeRules.isBlacklisted("Base.HarnessWhitelistWins"),
    "whitelist takes precedence over blacklist decisions")

local context = propertyReader.buildContext(scriptItem, inventoryItem)
T.equal(context.itemType, "Food", "PZ Item.getItemType is read")
T.equal(context.lvlSkillTrained, 3, "PZ Item.getLevelSkillTrained is read")
T.equal(context.description, "Canned preserved bean meal", "inventory description is read")
T.equal(context.weight, 0.5, "live weight overrides script weight")
T.equal(context.stackCount, 6, "live inventory stack count is read")
T.equal(context.conditionMax, 99, "live condition overrides script condition")
T.equal(context.hungerChange, -0.2, "signed hunger change is preserved")
T.equal(context.foodAge, 30, "live food age is read")
T.equal(context.hasRuntimeFoodAge, true, "runtime food age evidence is marked")
T.equal(context.fluidCategories[1], "Beverage", "fluid categories use the supported PZ category list")
T.equal(context.fluidCategories[2], "Liquid", "fluid category membership is preserved")

local replaceOnUseOnProbeCalled = false
local emptyReplaceOnUseOn = {}
function emptyReplaceOnUseOn:getReplaceOnUseOn() return nil end
function emptyReplaceOnUseOn:getReplaceOnUseOnString()
    replaceOnUseOnProbeCalled = true
    error("nullable replace-on-use probe must not call the unsafe formatter")
end
local signals = require "MarketSense/MS_PropertyReader_Signals"
T.equal(signals.preferReplaceOnUseOn(emptyReplaceOnUseOn, nil), "",
    "nullable replace-on-use metadata is safe")
T.falsy(replaceOnUseOnProbeCalled,
    "unsafe replace-on-use formatter is skipped for nil metadata")

local function foodDetails()
    return { category = "Food", primary = "Food", tags = { "Food" }, expandedTags = { "Food" } }
end

local function foodContext(age, rotten, extra)
    local context = {
        hungerChange = -0.3,
        thirstChange = 0,
        calories = 600,
        weight = 0.5,
        hasRuntimeFoodAge = true,
        hasRuntimeFoodState = true,
        foodAge = age,
        foodDaysFresh = 2,
        foodDaysRotten = 4,
        isRotten = rotten == true,
        isCantEat = false,
    }
    for key, value in pairs(extra or {}) do context[key] = value end
    return context
end

local freshFood = MarketSense.FoodPricing.calculate(foodContext(0, false), foodDetails())
local staleFood = MarketSense.FoodPricing.calculate(foodContext(3, false), foodDetails())
local rottenFood = MarketSense.FoodPricing.calculate(foodContext(4, true), foodDetails())
T.truthy(freshFood > staleFood, "stale food is cheaper than fresh food")
T.truthy(staleFood > rottenFood, "rotten food is cheaper than stale food")

local longShelfFood = MarketSense.FoodPricing.calculate(
    foodContext(0, false, { foodDaysFresh = 20, foodDaysRotten = 40 }), foodDetails()
)
T.truthy(longShelfFood > freshFood, "longer shelf life raises food value modestly")

local cookedFood = MarketSense.FoodPricing.calculate(
    foodContext(0, false, { isCooked = true }), foodDetails()
)
local burntFood = MarketSense.FoodPricing.calculate(
    foodContext(0, false, { isBurnt = true }), foodDetails()
)
T.truthy(cookedFood > freshFood, "cooked food receives one preparation benefit")
T.truthy(freshFood > burntFood, "burnt food receives one preparation penalty")

local beneficialFood = MarketSense.FoodPricing.calculate(
    foodContext(0, false, { unhappyChange = -10 }), foodDetails()
)
local harmfulFood = MarketSense.FoodPricing.calculate(
    foodContext(0, false, { hungerChange = 0.3, unhappyChange = 10 }), foodDetails()
)
T.truthy(freshFood > harmfulFood, "harmful signed changes lower food value")
T.truthy(beneficialFood > freshFood, "beneficial mood change raises food value")

local literatureContext = {
    fullType = "Base.HarnessSkillBook",
    skillTrained = "Carpentry",
    lvlSkillTrained = 3,
    maxLevelTrained = 5,
    learnedRecipes = { "MakePlank" },
    readType = "normal",
    canBeWrite = false,
    isLiteratureInstance = false,
    boredomChange = -10,
    unhappyChange = -2,
    stressChange = 0,
    weight = 0.2,
}
local literatureDetails = {
    category = "Literature",
    primary = "SkillBook",
    tags = { "SkillBook" },
    expandedTags = { "Literature", "SkillBook" },
    classificationDetails = { source = "lit_skillbook" },
}
local literatureScore = MarketSense.Pricing.calculateRawScore(literatureContext, literatureDetails)
T.equal(literatureDetails.priceHeuristic.model, "literature_v2",
    "literature pricing model is exposed")
T.equal(literatureDetails.priceHeuristic.status, "ready",
    "literature pricing model is ready")
T.truthy(literatureScore > 5, "literature usefulness raises its anchor")
literatureDetails.rawScore = literatureScore
local literaturePrice = MarketSense.Pricing.applyBalances(literatureContext, literatureDetails)
T.truthy(literaturePrice > literatureScore,
    "literature pricing maps heuristic utility into its currency band")

local staleLiterature = MarketSense.Pricing.applyOverridesOnly(literatureContext, {
    fullType = literatureContext.fullType,
    category = "Literature",
    primary = "SkillBook",
    tags = { "SkillBook" },
    rawScore = 999,
    price = 999,
}, true)
T.equal(staleLiterature.priceHeuristic.model, "literature_v2",
    "cached legacy literature score is rebuilt")
T.truthy(staleLiterature.price < 999, "cached legacy literature dollars are discarded")

local clothingContext = {
    fullType = "Base.HarnessJacket",
    bodyLocation = "Jacket",
    bodyLocationToken = "jacket",
    biteDefense = 10,
    scratchDefense = 20,
    bulletDefense = 0,
    insulation = 0.5,
    windResistance = 0.6,
    conditionMax = 10,
    condition = 10,
    conditionRatio = 1,
    weight = 1.0,
    runSpeedModifier = 0.95,
    combatSpeedModifier = 0.9,
}
local clothingDetails = {
    category = "Clothing",
    primary = "ClothingOuterwear",
    tags = { "ClothingOuterwear" },
    expandedTags = { "Clothing", "ClothingOuterwear" },
    classificationDetails = { source = "apparel_bodyloc" },
}
local clothingScore = MarketSense.Pricing.calculateRawScore(clothingContext, clothingDetails)
T.equal(clothingDetails.priceHeuristic.model, "clothing_v2",
    "clothing pricing model is exposed")
T.equal(clothingDetails.priceHeuristic.status, "ready",
    "clothing pricing model is ready")
T.truthy(clothingScore > 4, "clothing protection raises its anchor")
clothingDetails.rawScore = clothingScore
local clothingPrice = MarketSense.Pricing.applyBalances(clothingContext, clothingDetails)
T.truthy(clothingPrice >= 6 and clothingPrice <= 120,
    "clothing pricing maps heuristic utility into its currency band")

local staleClothing = MarketSense.Pricing.applyOverridesOnly(clothingContext, {
    fullType = clothingContext.fullType,
    category = "Clothing",
    primary = "ClothingOuterwear",
    tags = { "ClothingOuterwear" },
    rawScore = 999,
    price = 999,
}, true)
T.equal(staleClothing.priceHeuristic.model, "clothing_v2",
    "cached legacy clothing score is rebuilt")
T.truthy(staleClothing.price < 999, "cached legacy clothing dollars are discarded")

local containerContext = {
    fullType = "Base.HarnessBackpack",
    capacity = 27,
    weightReduction = 65,
    weight = 1.0,
    conditionMax = 10,
    condition = 10,
    conditionRatio = 1,
    canBeEquipped = "Back",
    bodyLocation = "Back",
    bodyLocationToken = "back",
    isFluidContainer = false,
    isActualLiquid = false,
}
local containerDetails = {
    category = "Container",
    primary = "ContainerBagBackpack",
    tags = { "ContainerBagBackpack" },
    expandedTags = { "Container", "ContainerBag", "ContainerBagBackpack" },
    yieldResolution = {
        status = "resolved",
        recipe = "OpenHarnessBackpack",
        outputs = { { fullType = "Base.Ration", quantity = 2 } },
    },
    classificationDetails = { source = "container_wearable" },
}
local containerScore = MarketSense.Pricing.calculateRawScore(containerContext, containerDetails)
T.equal(containerDetails.priceHeuristic.model, "container_v2",
    "container pricing model is exposed")
T.equal(containerDetails.priceHeuristic.status, "ready",
    "container pricing model is ready")
T.truthy(containerScore > 14, "container capacity and portability raise its anchor")
T.equal(containerDetails.priceHeuristic.yieldOutputCount, 1,
    "container heuristic exposes deterministic content yield evidence")
containerDetails.rawScore = containerScore
local containerPrice = MarketSense.Pricing.applyBalances(containerContext, containerDetails)
T.truthy(containerPrice > containerScore,
    "container pricing maps heuristic utility into its currency band")

local staleContainer = MarketSense.Pricing.applyOverridesOnly(containerContext, {
    fullType = containerContext.fullType,
    category = "Container",
    primary = "ContainerBagBackpack",
    tags = { "ContainerBagBackpack" },
    rawScore = 999,
    price = 999,
}, true)
T.equal(staleContainer.priceHeuristic.model, "container_v2",
    "cached legacy container score is rebuilt")
T.truthy(staleContainer.price < 999, "cached legacy container dollars are discarded")

local electronicsContext = {
    fullType = "Base.HarnessRadio",
    displayCategory = "Communications",
    itemType = "base:radio",
    weight = 1.0,
    conditionMax = 10,
    condition = 10,
    conditionRatio = 1,
    lightStrength = 1.5,
    lightDistance = 8,
    deviceDataAvailable = true,
    deviceData = {
        isBatteryPowered = true,
        hasBattery = true,
        isTelevision = false,
        isTwoWay = true,
        isPortable = true,
        transmitRange = 250,
        power = 1,
    },
    capabilities = {
        capabilities = { "radio_communication" },
        requirements = { "electricity" },
        evidence = { "radio_device_data" },
        powerSource = "battery",
        available = false,
    },
}
local electronicsDetails = {
    category = "Electronics",
    primary = "ElectronicsRadio",
    tags = { "ElectronicsRadio" },
    expandedTags = { "ElectronicsRadio", "Electronics" },
    classificationDetails = { source = "electronics_radio_type", tag = "ElectronicsRadio" },
}
local electronicsScore = MarketSense.Pricing.calculateRawScore(
    electronicsContext, electronicsDetails
)
T.equal(electronicsDetails.priceHeuristic.model, "electronics_v2",
    "electronics pricing model is exposed")
T.equal(electronicsDetails.priceHeuristic.status, "ready",
    "electronics pricing model is ready")
T.truthy(electronicsScore > 14, "electronics function raises its anchor")
T.equal(electronicsDetails.priceHeuristic.deviceTransmitRange, 250,
    "electronics heuristic exposes radio device evidence")
electronicsDetails.rawScore = electronicsScore
local electronicsPrice = MarketSense.Pricing.applyBalances(electronicsContext, electronicsDetails)
T.truthy(electronicsPrice > electronicsScore,
    "electronics pricing maps heuristic utility into its currency band")

local staleElectronics = MarketSense.Pricing.applyOverridesOnly(electronicsContext, {
    fullType = electronicsContext.fullType,
    category = "Electronics",
    primary = "ElectronicsRadio",
    tags = { "ElectronicsRadio" },
    rawScore = 999,
    price = 999,
}, true)
T.equal(staleElectronics.priceHeuristic.model, "electronics_v2",
    "cached legacy electronics score is rebuilt")
T.truthy(staleElectronics.price < 999,
    "cached legacy electronics dollars are discarded")

local medicalContext = {
    fullType = "Base.HarnessBandage",
    displayCategory = "FirstAid",
    itemType = "base:medical",
    lootType = "medical",
    weight = 0.1,
    conditionMax = 1,
    condition = 1,
    conditionRatio = 1,
    isMedicalLoot = true,
    canBandage = true,
    bandagePower = 1.0,
    reduceInfectionPower = 0.0,
    alcoholPower = 0.0,
    useSelf = false,
    useDelta = 1.0,
    maxUses = 1,
    remainingUsesRatio = 1,
    replaceOnUse = "Base.SoiledBandage",
}
local medicalDetails = {
    category = "Medical",
    primary = "FirstAid",
    tags = { "FirstAid" },
    expandedTags = { "FirstAid" },
    yieldResolution = {
        status = "resolved",
        recipe = "OpenHarnessMedicalKit",
        outputs = { { fullType = "Base.HarnessBandage", quantity = 2 } },
    },
    classificationDetails = { source = "medical_display", tag = "FirstAid" },
}
local medicalScore = MarketSense.Pricing.calculateRawScore(medicalContext, medicalDetails)
T.equal(medicalDetails.priceHeuristic.model, "medical_v2",
    "medical pricing model is exposed")
T.equal(medicalDetails.priceHeuristic.status, "ready",
    "medical pricing model is ready")
T.truthy(medicalScore > 5, "medical treatment raises its anchor")
T.equal(medicalDetails.priceHeuristic.bandagePower, 1.0,
    "medical heuristic exposes treatment evidence")
T.equal(medicalDetails.priceHeuristic.yieldOutputCount, 1,
    "medical heuristic exposes deterministic yield evidence")
medicalDetails.rawScore = medicalScore
local medicalPrice = MarketSense.Pricing.applyBalances(medicalContext, medicalDetails)
T.truthy(medicalPrice > medicalScore,
    "medical pricing maps heuristic utility into its currency band")

local staleMedical = MarketSense.Pricing.applyOverridesOnly(medicalContext, {
    fullType = medicalContext.fullType,
    category = "Medical",
    primary = "FirstAid",
    tags = { "FirstAid" },
    rawScore = 999,
    price = 999,
}, true)
T.equal(staleMedical.priceHeuristic.model, "medical_v2",
    "cached legacy medical score is rebuilt")
T.truthy(staleMedical.rawScore ~= 999,
    "cached legacy medical score is discarded before band mapping")

local buildingContext = {
    fullType = "Base.HarnessStorageCrate",
    displayCategory = "Furniture",
    itemType = "base:moveable",
    isMoveable = true,
    canBeEquipped = false,
    weight = 3.0,
    conditionMax = 100,
    condition = 100,
    conditionRatio = 1,
    capacity = 24,
    weightReduction = 0,
    worldObjectSprite = "furniture_storage",
    worldStaticModel = "crate_model",
    worldObjectEvidence = {
        available = true,
        objectClass = "IsoObject",
        customName = "crate",
        groupName = "storage",
        containerType = "crate",
        containerCapacity = 24,
        surface = 0,
        isTable = false,
        isTableTop = false,
        genericCraftingSurface = false,
    },
    capabilities = {
        available = true,
        capabilities = { "storage_surface" },
        requirements = {},
        evidence = { "world.furniture.storage" },
        powerSource = "",
    },
}
local buildingDetails = {
    category = "Building",
    primary = "BuildingFurnitureStorage",
    tags = { "BuildingFurnitureStorage" },
    expandedTags = { "BuildingFurnitureStorage", "BuildingFurniture", "Building" },
    classificationDetails = { source = "building_display", tag = "BuildingFurnitureStorage" },
    yieldResolution = {
        status = "resolved",
        recipe = "OpenHarnessCrate",
        outputs = { { fullType = "Base.HarnessPlank", quantity = 4, resolution = "exact" } },
    },
}
local buildingScore = MarketSense.Pricing.calculateRawScore(buildingContext, buildingDetails)
T.equal(buildingDetails.priceHeuristic.model, "building_usage_v2",
    "building pricing model is exposed")
T.equal(buildingDetails.priceHeuristic.status, "ready",
    "building pricing model is ready")
T.truthy(buildingScore > 5, "building utility raises its anchor")
T.equal(buildingDetails.priceHeuristic.capabilities[1], "storage_surface",
    "building heuristic exposes verified capability evidence")
T.equal(buildingDetails.priceHeuristic.worldContainerCapacity, 24,
    "building heuristic exposes world container capacity")
T.equal(buildingDetails.priceHeuristic.yieldOutputQuantity, 4,
    "building heuristic exposes deterministic bundle quantity")
buildingDetails.rawScore = buildingScore
local buildingPrice = MarketSense.Pricing.applyBalances(buildingContext, buildingDetails)
T.truthy(buildingPrice > buildingScore,
    "building pricing maps heuristic utility into its currency band")

local staleBuilding = MarketSense.Pricing.applyOverridesOnly(buildingContext, {
    fullType = buildingContext.fullType,
    category = "Building",
    primary = "BuildingFurnitureStorage",
    tags = { "BuildingFurnitureStorage" },
    rawScore = 999,
    price = 999,
}, true)
T.equal(staleBuilding.priceHeuristic.model, "building_usage_v2",
    "cached legacy building score is rebuilt")
T.truthy(staleBuilding.price < 999,
    "cached legacy building dollars are discarded")

local resourceContext = {
    fullType = "Base.HarnessMetalOre",
    typeName = "HarnessMetalOre",
    displayCategory = "Material",
    itemType = "base:normal",
    displayName = "Harness metal ore",
    description = "a bundle of iron ore",
    worldStaticModel = "HarnessMetalOre",
    weight = 2.0,
    canStack = "true",
    stackCount = 6,
    conditionMax = 100,
    condition = 100,
    conditionRatio = 1,
    isCraftRecipeProduct = false,
    canSpawnAsLoot = true,
    canBeForaged = false,
    isMoveable = false,
    isDrainable = false,
    isDrainableInstance = false,
    useDelta = 0,
    isPoison = false,
    isDung = false,
    openingRecipe = "OpenHarnessOreBundle",
    doubleClickRecipe = "",
    replaceOnDeplete = "",
}
local resourceDetails = {
    category = "Resource",
    primary = "MaterialMetalworking",
    tags = { "MaterialMetalworking" },
    expandedTags = { "Resource", "Material", "MaterialMetalworking" },
    classificationDetails = {
        source = "material_metalworking_evidence",
        tag = "MaterialMetalworking",
    },
    yieldResolution = {
        status = "resolved",
        recipe = "OpenHarnessOreBundle",
        outputs = {
            { fullType = "Base.HarnessIronChunk", quantity = 4, resolution = "exact" },
        },
    },
}
local resourceScore = MarketSense.Pricing.calculateRawScore(resourceContext, resourceDetails)
T.equal(resourceDetails.priceHeuristic.model, "resource_v2",
    "resource pricing model is exposed")
T.equal(resourceDetails.priceHeuristic.status, "ready",
    "resource pricing model is ready")
T.truthy(resourceScore > 5, "resource utility raises its anchor")
T.equal(resourceDetails.priceHeuristic.materialFamily, "Metalworking",
    "resource heuristic exposes material family")
T.equal(resourceDetails.priceHeuristic.materialForm, "bundle",
    "resource heuristic exposes package/material form")
T.equal(resourceDetails.priceHeuristic.unbundleCandidate, true,
    "resource heuristic marks package candidates")
T.equal(resourceDetails.priceHeuristic.yieldOutputCount, 1,
    "resource heuristic exposes deterministic child output count")
T.equal(resourceDetails.priceHeuristic.yieldOutputQuantity, 4,
    "resource heuristic exposes deterministic child quantity")
resourceDetails.rawScore = resourceScore
local resourcePrice = MarketSense.Pricing.applyBalances(resourceContext, resourceDetails)
T.truthy(resourcePrice > resourceScore,
    "resource pricing maps heuristic utility into its currency band")

local staleResource = MarketSense.Pricing.applyOverridesOnly(resourceContext, {
    fullType = resourceContext.fullType,
    category = "Resource",
    primary = "MaterialMetalworking",
    tags = { "MaterialMetalworking" },
    rawScore = 999,
    price = 999,
}, true)
T.equal(staleResource.priceHeuristic.model, "resource_v2",
    "cached legacy resource score is rebuilt")
T.truthy(staleResource.price < 999,
    "cached legacy resource dollars are discarded")

local miscContext = {
    fullType = "Base.HarnessFishingBundle",
    typeName = "HarnessFishingBundle",
    displayCategory = "Fishing",
    itemType = "base:normal",
    displayName = "Harness fishing bundle",
    description = "a bundle of fishing lures",
    worldStaticModel = "HarnessFishingBundle",
    weight = 1.5,
    weightEmpty = 0.2,
    canStack = "true",
    stackCount = 2,
    conditionMax = 100,
    condition = 100,
    conditionRatio = 1,
    canSpawnAsLoot = true,
    canBeForaged = false,
    isCraftRecipeProduct = false,
    isMoveable = false,
    canStoreWater = false,
    isFishingLure = true,
    isDrainable = false,
    isDrainableInstance = false,
    isPackaged = true,
    isPoison = false,
    isDung = false,
    openingRecipe = "OpenHarnessFishingBundle",
    doubleClickRecipe = "",
    replaceOnDeplete = "",
    replaceOnUse = "",
    isDisappearOnUse = false,
    capabilities = {
        available = false,
        capabilities = {},
        requirements = {},
        evidence = {},
        powerSource = "",
    },
}
local miscDetails = {
    category = "Misc",
    primary = "MiscFishing",
    tags = { "MiscFishing" },
    expandedTags = { "Misc", "MiscFishing" },
    classificationDetails = {
        source = "misc_display_or_fishing_tag",
        tag = "MiscFishing",
    },
    yieldResolution = {
        status = "resolved",
        recipe = "OpenHarnessFishingBundle",
        outputs = {
            { fullType = "Base.HarnessFishingLure", quantity = 6, resolution = "exact" },
        },
    },
}
local miscScore = MarketSense.Pricing.calculateRawScore(miscContext, miscDetails)
T.equal(miscDetails.priceHeuristic.model, "misc_v2",
    "misc pricing model is exposed")
T.equal(miscDetails.priceHeuristic.status, "ready",
    "misc pricing model is ready")
T.truthy(miscScore > 2, "verified Misc utility raises its anchor")
T.equal(miscDetails.priceHeuristic.subtype, "MiscFishing",
    "misc heuristic exposes its subcategory")
T.equal(miscDetails.priceHeuristic.signals[1], "fishing_lure",
    "misc heuristic exposes direct utility signals")
T.equal(miscDetails.priceHeuristic.unbundleCandidate, true,
    "misc heuristic marks package candidates")
T.equal(miscDetails.priceHeuristic.yieldOutputCount, 1,
    "misc heuristic exposes deterministic child output count")
T.equal(miscDetails.priceHeuristic.yieldOutputQuantity, 6,
    "misc heuristic exposes deterministic child quantity")
miscDetails.rawScore = miscScore
local miscPrice = MarketSense.Pricing.applyBalances(miscContext, miscDetails)
T.truthy(miscPrice > miscScore,
    "Misc pricing maps heuristic utility into its currency band")

local staleMisc = MarketSense.Pricing.applyOverridesOnly(miscContext, {
    fullType = miscContext.fullType,
    category = "Misc",
    primary = "MiscFishing",
    tags = { "MiscFishing" },
    rawScore = 999,
    price = 999,
}, true)
T.equal(staleMisc.priceHeuristic.model, "misc_v2",
    "cached legacy Misc score is rebuilt")
T.truthy(staleMisc.price < 999,
    "cached legacy Misc dollars are discarded")

local toolContext = {
    fullType = "Base.HarnessBlowtorch",
    conditionMax = 100,
    condition = 47,
    conditionRatio = 0.47,
    conditionLowerChance = 10,
    useDelta = 0.0625,
    maxUses = 16,
    currentUsesFloat = 0.75,
    remainingUsesRatio = 0.75,
    weightEmpty = 0.5,
    weight = 1.5,
    mechanicType = 0,
    capacity = 0,
    weightReduction = 0,
    isDrainable = true,
    isDrainableInstance = true,
    canBeEquipped = "",
    isTwoHandWeapon = false,
    acceptItemFunction = "",
}
local toolDetails = {
    category = "Tool",
    primary = "ToolWelding",
    tags = { "ToolWelding" },
    expandedTags = { "Tool", "ToolWelding" },
    classificationDetails = { source = "tool_tag", tag = "blowtorch" },
}
MarketSense.ToolRecipeDemand.setRecipeIndex({
    [toolContext.fullType] = {
        {
            recipe = "WeldHarnessFrame", inputAmount = 1, inputCount = 3,
            inputIndex = 1, reusable = true, toolFlag = false, mode = "keep",
        },
        {
            recipe = "RepairHarness", inputAmount = 1, inputCount = 2,
            inputIndex = 2, reusable = true, toolFlag = true, mode = "keep",
        },
    },
})
local toolScore = MarketSense.Pricing.calculateRawScore(toolContext, toolDetails)
T.equal(toolDetails.priceHeuristic.model, "tool_v2",
    "tool pricing model is exposed")
T.equal(toolDetails.priceHeuristic.status, "ready",
    "tool pricing model is ready")
T.equal(toolDetails.priceHeuristic.recipeDemand.reusableRecipeCount, 2,
    "tool recipe demand counts reusable recipes")
T.equal(toolDetails.priceHeuristic.recipeCriticality, "low",
    "small recipe demand remains low criticality")
T.truthy(toolScore > 8, "recipe demand raises tool score")
T.equal(toolDetails.priceHeuristic.maxUses, 16,
    "tool heuristic exposes total drainable uses")
T.equal(toolDetails.priceHeuristic.remainingUsesRatio, 0.75,
    "tool heuristic exposes remaining drainable uses")
T.equal(toolDetails.priceHeuristic.conditionLowerChance, 10,
    "tool heuristic exposes condition-loss evidence")
toolDetails.rawScore = toolScore
local toolPrice = MarketSense.Pricing.applyBalances(toolContext, toolDetails)
T.truthy(toolPrice > toolScore,
    "tool pricing maps recipe-driven utility into its currency band")

local hybridDetails = {
    category = "Weapon",
    primary = "WeaponSmallBlunt",
    tags = { "WeaponSmallBlunt" },
    expandedTags = { "Weapon", "WeaponSmallBlunt" },
    weaponEvidence = { mechanicalClass = "WeaponSmallBlunt" },
}
local hybridScore = MarketSense.Pricing.calculateRawScore(toolContext, hybridDetails)
T.equal(hybridDetails.priceHeuristic.recipeDemand.reusableRecipeCount, 2,
    "weapon/tool hybrids expose reusable recipe demand")
T.truthy(hybridScore > 10,
    "weapon/tool hybrids receive verified recipe utility")

local staleTool = MarketSense.Pricing.applyOverridesOnly(toolContext, {
    fullType = toolContext.fullType,
    category = "Tool",
    primary = "ToolWelding",
    tags = { "ToolWelding" },
    rawScore = 999,
    price = 999,
}, true)
T.equal(staleTool.priceHeuristic.model, "tool_v2",
    "cached legacy tool score is rebuilt")
T.truthy(staleTool.price < 999, "cached legacy tool dollars are discarded")

local details = assert(api.GetPriceDetails(scriptItem.fullName, true))
T.equal(details.category, "Food", "food root")
T.equal(details.primary, "FoodNonPerishableCanned", "description drives canned subtype")
T.equal(details.price, 77, "exact item price override is authoritative")
T.equal(details.stock.min, 2, "item stock override minimum")
T.equal(details.stock.max, 4, "item stock override maximum")
T.equal(type(details.balanceAudit), "table", "audit is present")

local debugDetails = assert(api.DebugItem(scriptItem.fullName, false))
T.equal(debugDetails.availability.status, "uncertain", "debug exposes Lua availability")
T.equal(debugDetails.marketEligible, false, "uncertain item is not market eligible")
T.equal(type(debugDetails.yieldResolution), "table", "debug exposes yield resolution")

local tags = api.GetTags(scriptItem.fullName)
T.equal(tags.primary, details.primary, "public tag primary")
T.equal(tags.category, details.category, "public tag category")
local yieldResolution = api.GetYieldResolution(scriptItem.fullName)
T.equal(type(yieldResolution), "table", "public yield resolver")
T.equal(yieldResolution.status, "not_detected", "public yield resolver status")

api.ClearRuntimeCache()
local withoutAudit = assert(api.GetPriceDetails(scriptItem.fullName, false))
T.falsy(withoutAudit.balanceAudit, "non-audit result does not include audit")
local withAudit = assert(api.GetPriceDetails(scriptItem.fullName, true))
T.equal(type(withAudit.balanceAudit), "table", "audit cache miss is repaired")

T.falsy(api.GetPriceDetails(nil), "invalid full type is rejected")
T.equal(type(api.IsItemRuntimeDebugEnabled()), "boolean", "debug API is boolean")

local fullCondition = assert(api.GetPriceDetailsForInstance(
    weaponScriptItem.fullName, weaponInstance(100), true
))
local halfCondition = assert(api.GetPriceDetailsForInstance(
    weaponScriptItem.fullName, weaponInstance(50), true
))
local brokenCondition = assert(api.GetPriceDetailsForInstance(
    weaponScriptItem.fullName, weaponInstance(0), true
))
T.equal(fullCondition.primary, "WeaponSpear", "instance pricing keeps spear leaf")
T.equal(fullCondition.weaponEvidence.mechanicalClass, "WeaponSpear", "instance exposes melee evidence")
T.equal(fullCondition.priceHeuristic.model, "weapon_melee_v3", "weapon pricing model is exposed")
T.equal(fullCondition.priceHeuristic.status, "ready", "weapon pricing model is ready")
T.truthy(fullCondition.price > halfCondition.price, "weapon condition affects price")
T.truthy(halfCondition.price > brokenCondition.price, "broken weapon condition reduces price")
T.equal(fullCondition.priceHeuristic.conditionRatio, 1, "full condition ratio is visible")
T.equal(halfCondition.priceHeuristic.conditionRatio, 0.5, "half condition ratio is visible")
T.equal(api.GetPriceForInstance(weaponScriptItem.fullName, weaponInstance(100)),
    fullCondition.price, "instance price convenience API uses the same evaluator")

local staleWeapon = MarketSense.Pricing.applyOverridesOnly(weaponScriptItem.fullName, {
    fullType = weaponScriptItem.fullName,
    category = "Weapon",
    primary = "WeaponSpear",
    tags = { "WeaponSpear" },
    rawScore = 999,
    price = 999,
}, true)
T.equal(staleWeapon.priceHeuristic.model, "weapon_melee_v3",
    "cached legacy weapon score is rebuilt")
T.truthy(staleWeapon.price > 0 and staleWeapon.price ~= 999,
    "cached legacy weapon dollars are discarded")

registry.state.catalog = {
    items = {
        [scriptItem.fullName] = {
            fullType = scriptItem.fullName,
            category = details.category,
            primary = details.primary,
            price = details.price,
        },
    },
}
local registryDetail = assert(api.GetRegistryDetails(scriptItem.fullName))
T.equal(registryDetail.primary, details.primary, "registry detail lookup")
local allKnown = api.GetAllKnownItems()
T.truthy(allKnown[scriptItem.fullName], "registry known-item lookup")
allKnown[scriptItem.fullName].price = -1
T.truthy(registry.state.catalog.items[scriptItem.fullName].price > 0, "registry returns a copy")

local previousEnsureLoaded = registry.ensureLoaded
local receivedForce
registry.ensureLoaded = function(force)
    receivedForce = force
    return "mock-catalog"
end
T.equal(api.EnsureRuntimeRegistryLoaded(true), "mock-catalog", "registry load wrapper result")
T.equal(receivedForce, true, "registry force flag is forwarded")
registry.ensureLoaded = previousEnsureLoaded

T.finish("marketsense_api_smoke")
