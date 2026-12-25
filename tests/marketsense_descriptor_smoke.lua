local T = require "tests/support/test"
T.addPackagePaths()

local theme = assert(T.load("MarketSense/signatures/TagFilters/MS_filter_Theme.lua"))
local rarity = assert(T.load("MarketSense/signatures/TagFilters/MS_filter_Rarity.lua"))
local availability = assert(require "MarketSense/MS_ItemAvailability")

local function hasTag(tags, wanted)
    for _, tag in ipairs(tags or {}) do
        if tag == wanted then return true end
    end
    return false
end

local function context(fullType, displayName, insulation, windResistance)
    return {
        fullType = fullType,
        fullLower = string.lower(fullType),
        idLower = string.lower(string.match(fullType, "[^%.]+$") or fullType),
        displayNameLower = string.lower(displayName or ""),
        descriptionLower = "",
        displayCategoryLower = "clothing",
        itemTypeLower = "clothing",
        bodyLocationLower = "torso",
        worldStaticModelLower = "",
        worldObjectSpriteLower = "",
        insulation = insulation or 0,
        insulationAvailable = insulation ~= nil,
        windResistance = windResistance or 0,
        windResistanceAvailable = windResistance ~= nil,
    }
end

local function foodContext(fullType, displayName, calories, lipids, proteins,
    carbohydrates, thirstChange)
    return {
        fullType = fullType,
        fullLower = string.lower(fullType),
        idLower = string.lower(string.match(fullType, "[^%.]+$") or fullType),
        displayNameLower = string.lower(displayName or ""),
        descriptionLower = "",
        displayCategoryLower = "food",
        itemTypeLower = "food",
        bodyLocationLower = "",
        worldStaticModelLower = "",
        worldObjectSpriteLower = "",
        isFoodInstance = true,
        hasFoodNutritionEvidence = true,
        calories = calories,
        lipids = lipids,
        proteins = proteins,
        carbohydrates = carbohydrates,
        thirstChange = thirstChange,
    }
end

local guacamole = context("Base.Guacamole", "Guacamole")
local guacamoleResult = theme.apply(guacamole, { tags = {} })
T.falsy(hasTag(guacamoleResult.tags, "Theme.Militia"),
    "guacamole is not militia-themed")
T.falsy(hasTag(guacamoleResult.tags, "Theme.Camouflage"),
    "guacamole is not camouflage-themed")

local noBackpack = context("Base.SCBA_NoBackpack", "SCBA No Backpack")
local noBackpackResult = theme.apply(noBackpack, { tags = {} })
T.falsy(hasTag(noBackpackResult.tags, "Theme.Survival"),
    "no-backpack variant is not survival backpack gear")

local jacket = context("Base.CamoDenimLeatherJacket", "Camo Denim Leather Jacket", 0.85, 0.90)
local jacketResult = theme.apply(jacket, { tags = {} })
T.falsy(hasTag(jacketResult.tags, "Theme.Camouflage"), "retired camo theme is not emitted")
T.falsy(hasTag(jacketResult.tags, "Theme.Denim"), "retired denim theme is not emitted")
T.falsy(hasTag(jacketResult.tags, "Theme.Leather"), "retired leather theme is not emitted")
T.falsy(hasTag(jacketResult.tags, "Theme.Thermal"), "retired thermal theme is not emitted")
T.truthy(hasTag(jacketResult.tags, "Theme.Winter"), "high-insulation clothing is winter gear")
T.falsy(hasTag(jacketResult.tags, "Theme.Summer"), "retired summer theme is not emitted")

local summerShirt = context("Base.TShirt", "T-Shirt", 0.15, 0.10)
local summerShirtResult = theme.apply(summerShirt, { tags = {} })
T.falsy(hasTag(summerShirtResult.tags, "Theme.Winter"), "light shirt is not winter gear")

local raincoat = context("Base.Raincoat", "Rain Coat", 0.40, 0.20)
local raincoatResult = theme.apply(raincoat, { tags = {} })
T.truthy(hasTag(raincoatResult.tags, "Theme.Rain"), "raincoat is rain gear")

local waterproofJacket = context("Base.WaterproofJacket", "Waterproof Jacket", 0.40, 0.20)
waterproofJacket.waterResistance = 0.75
local waterproofResult = theme.apply(waterproofJacket, { tags = {} })
T.truthy(hasTag(waterproofResult.tags, "Theme.Rain"),
    "measured water resistance identifies rain gear")

local nutrientFood = foodContext("Base.NutrientMeal", "Nutrient Meal", 500, 25, 30, 45, -0.20)
local nutrientResult = theme.apply(nutrientFood, { tags = {} })
T.falsy(hasTag(nutrientResult.tags, "Theme.HighCalorie"), "retired macro theme HighCalorie not emitted")
T.falsy(hasTag(nutrientResult.tags, "Theme.HighFat"), "retired macro theme HighFat not emitted")
T.falsy(hasTag(nutrientResult.tags, "Theme.HighProtein"), "retired macro theme HighProtein not emitted")
T.falsy(hasTag(nutrientResult.tags, "Theme.HighCarbohydrate"), "retired macro theme HighCarbohydrate not emitted")

local radioContext = context("Base.WalkieTalkie", "Walkie Talkie", 0, 0)
radioContext.displayCategoryLower = "electronics"
radioContext.itemTypeLower = "electronics"
radioContext.bodyLocationLower = ""
local radioResult = theme.apply(radioContext, { tags = {} })
T.truthy(hasTag(radioResult.tags, "Theme.Communication"),
    "walkie-talkie receives Theme.Communication")

local verifiedRadio = radioContext
verifiedRadio.deviceDataAvailable = true
verifiedRadio.deviceData = { isTwoWay = true }
local verifiedRadioResult = theme.apply(verifiedRadio, { tags = {} })
T.truthy(hasTag(verifiedRadioResult.tags, "Theme.Communication"),
    "deviceData identifies Theme.Communication")
T.truthy(hasTag(verifiedRadioResult.tags, "Theme.Power"),
    "deviceData identifies Theme.Power")

-- Verify new orthogonal axes (Craft, Trade, Tier, Role, Facets)
local craftFilter = assert(T.load("MarketSense/signatures/TagFilters/MS_filter_Craft.lua"))
local tradeFilter = assert(T.load("MarketSense/signatures/TagFilters/MS_filter_Trade.lua"))
local tierFilter = assert(T.load("MarketSense/signatures/TagFilters/MS_filter_Tier.lua"))
local roleFilter = assert(T.load("MarketSense/signatures/TagFilters/MS_filter_Role.lua"))
local facetsFilter = assert(T.load("MarketSense/signatures/TagFilters/MS_filter_Facets.lua"))

local m16Ctx = context("Base.AssaultRifle", "M16 Assault Rifle", 0, 0)
m16Ctx.magazineType = "Base.556Clip"
m16Ctx.maxDamage = 1.6
m16Ctx.maxRange = 22
m16Ctx.isRanged = true
local m16Res = { category = "Weapon", primary = "FirearmRifle", tags = { "FirearmRifle" } }
facetsFilter.apply(m16Ctx, m16Res)
craftFilter.apply(m16Ctx, m16Res)
tradeFilter.apply(m16Ctx, m16Res)
roleFilter.apply(m16Ctx, m16Res)
tierFilter.apply(m16Ctx, m16Res)
T.truthy(hasTag(m16Res.tags, "FireMode.Auto"), "M16 gets FireMode.Auto")
T.truthy(hasTag(m16Res.tags, "Feed.DetachableMag"), "M16 gets Feed.DetachableMag")
T.truthy(hasTag(m16Res.tags, "Craft.Military"), "M16 gets Craft.Military")
T.truthy(hasTag(m16Res.tags, "Trade.Specialty"), "M16 gets Trade.Specialty")
T.truthy(hasTag(m16Res.tags, "Role.WeaponCapable"), "M16 gets Role.WeaponCapable")

local plushCtx = context("Base.SpiffoPlushie", "Spiffo Plushie", 0, 0)
local plushRes = { category = "Misc", primary = "Memento", tags = { "Memento" } }
tradeFilter.apply(plushCtx, plushRes)
T.truthy(hasTag(plushRes.tags, "Trade.Novelty"), "Spiffo plushie gets Trade.Novelty")

T.equal(tierFilter.tierFromRatio(0.40), "Tier.1", "ratio < 0.55 -> Tier.1")
T.equal(tierFilter.tierFromRatio(0.75), "Tier.2", "ratio 0.55-0.95 -> Tier.2")
T.equal(tierFilter.tierFromRatio(1.10), "Tier.3", "ratio 0.95-1.45 -> Tier.3")
T.equal(tierFilter.tierFromRatio(1.80), "Tier.4", "ratio 1.45-2.20 -> Tier.4")
T.equal(tierFilter.tierFromRatio(2.60), "Tier.5", "ratio > 2.20 -> Tier.5")

availability.state = {
    built = true,
    records = {
        ["Base.RareHarness"] = {
            channels = { loot = true }, references = { "runtime:ProceduralDistributions:Harness.items" },
            exclusions = {}, engineSignals = {}, lootSources = { ProceduralDistributions = true },
            lootEntryCount = 1, lootWeightedEntryCount = 1, lootWeightSum = 1,
            lootRelativeWeightSum = 0.04,
        },
    },
}
local rareResult = rarity.apply(context("Base.RareHarness", "Rare Harness"), { tags = {} })
T.truthy(hasTag(rareResult.tags, "Rarity.Rare"), "loot rarity tag")
T.equal(rareResult.details.rarityEvidence.source, "loot_distribution",
    "loot rarity evidence source")

availability.state = {
    built = true,
    records = {
        ["Base.Copper"] = {
            channels = { loot = true }, references = {}, exclusions = {}, engineSignals = {},
            lootSources = {}, lootEntryCount = 0, lootWeightedEntryCount = 0,
            lootWeightSum = 0, lootRelativeWeightSum = 0,
        },
    },
}
local copperResult = rarity.apply(context("Base.Copper", "Copper"), { tags = {} })
T.truthy(hasTag(copperResult.tags, "Rarity.Common"),
    "copper does not inherit a removed cop substring heuristic")

T.finish("marketsense_descriptor_smoke")
