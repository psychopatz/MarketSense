-- Wave M6: Anti-Hardcoding Proof (Clone-Mod Symmetry across all 13 categories),
-- 5-Archetype Synthetic Workshop Mod Stress Suite, Mod Origin Resolver test,
-- and O(1) GetPrice hot-path performance gate.

local T = require "tests/support/test"
T.addPackagePaths()

local AutoTag = assert(T.load("MarketSense/MS_AutoTag.lua"))
local Pricing = assert(T.load("MarketSense/MS_Pricing.lua"))
assert(T.load("MarketSense/MS_PublicAPI.lua"))
local TransformPricing = assert(T.load("MarketSense/Pricing/MS_TransformPricing.lua"))
local ModOrigin = assert(T.load("MarketSense/MS_ModOriginResolver.lua"))
local debugQueryPath = string.gsub(
    T.path("MarketSense/MS_AutoTag.lua"),
    "/shared/MarketSense/MS_AutoTag%.lua$",
    "/client/MarketSense/MS_ItemCatalogDebug_Query.lua"
)
local DebugQuery = assert(dofile(debugQueryPath))
local Config = MarketSense.ItemRuntimeConfig

-- Disable per-item hash variation so Clone-Mod Symmetry asserts exact $ equality.
local prevVariation = Config.pricing and Config.pricing.variationEnabled
if Config.pricing then
    Config.pricing.variationEnabled = false
end

local function makeContext(spec)
    local ft = tostring(spec.fullType)
    local modName, itemId = string.match(ft, "^([^%.]+)%.(.+)$")
    modName = modName or "Base"
    itemId = itemId or ft
    local ctx = {
        fullType = ft,
        fullLower = string.lower(ft),
        moduleName = modName,
        id = itemId,
        idLower = string.lower(itemId),
        displayName = spec.displayName or itemId,
        displayNameLower = string.lower(spec.displayName or itemId),
        displayCategory = spec.displayCategory or "",
        displayCategoryLower = string.lower(spec.displayCategory or ""),
        displayCategoryToken = string.lower(spec.displayCategory or ""),
        itemType = spec.itemType or "Normal",
        itemTypeLower = string.lower(spec.itemType or "Normal"),
        sourceModId = spec.sourceModId or "Vanilla",
        weight = spec.weight or 1.0,
        conditionMax = spec.conditionMax or 10,
        condition = spec.condition or spec.conditionMax or 10,
        conditionRatio = 1.0,
        conditionLowerChance = spec.conditionLowerChance or 15,
        minDamage = spec.minDamage,
        maxDamage = spec.maxDamage,
        maxRange = spec.maxRange,
        maxHit = spec.maxHit,
        hitChance = spec.hitChance,
        aimingTime = spec.aimingTime,
        isRanged = spec.isRanged,
        isAimedFirearm = spec.isAimedFirearm,
        ammoType = spec.ammoType,
        magazineType = spec.magazineType,
        isTwoHandWeapon = spec.isTwoHandWeapon,
        weaponCategories = spec.weaponCategories,
        biteDefense = spec.biteDefense,
        scratchDefense = spec.scratchDefense,
        bulletDefense = spec.bulletDefense,
        insulation = spec.insulation,
        insulationAvailable = spec.insulation ~= nil,
        windResistance = spec.windResistance,
        windResistanceAvailable = spec.windResistance ~= nil,
        waterResistance = spec.waterResistance,
        bodyLocation = spec.bodyLocation,
        bodyLocationLower = string.lower(spec.bodyLocation or ""),
        capacity = spec.capacity,
        weightReduction = spec.weightReduction,
        canStoreWater = spec.canStoreWater,
        fluidCapacity = spec.fluidCapacity,
        isFluidContainer = spec.isFluidContainer,
        calories = spec.calories,
        hungerChange = spec.hungerChange,
        daysFresh = spec.daysFresh,
        foodDaysFresh = spec.daysFresh,
        isFoodInstance = spec.isFoodInstance,
        hasFoodNutritionEvidence = spec.isFoodInstance,
        skillTrained = spec.skillTrained,
        maxLevelTrained = spec.maxLevelTrained,
        learnedRecipes = spec.learnedRecipes,
        canSpawnAsLoot = spec.canSpawnAsLoot,
        isCraftRecipeProduct = spec.isCraftRecipeProduct,
        deviceData = spec.deviceData,
        lightCanEmit = spec.lightCanEmit,
        lightStrength = spec.lightStrength,
        tags = spec.scriptTags or {},
    }
    return ctx
end

local function evaluate(spec)
    local ctx = makeContext(spec)
    local details = AutoTag.generate(ctx)
    details.fullType = ctx.fullType
    details.sourceModId = ctx.sourceModId
    details.rawScore = Pricing.calculateRawScore(ctx, details)
    details.price = Pricing.applyBalances(ctx, details)
    return details
end

local function tagSetKey(tags)
    local copy = {}
    for i = 1, #(tags or {}) do
        local t = tostring(tags[i])
        if string.sub(t, 1, 7) ~= "Origin." then
            copy[#copy + 1] = t
        end
    end
    for i = 2, #copy do
        local v = copy[i]
        local j = i - 1
        while j >= 1 and copy[j] > v do
            copy[j + 1] = copy[j]
            j = j - 1
        end
        copy[j + 1] = v
    end
    return table.concat(copy, "|")
end

local function hasTag(tags, wanted)
    for i = 1, #(tags or {}) do
        if tags[i] == wanted then return true end
    end
    return false
end

-- ============================================================================
-- 1. CLONE-MOD SYMMETRY TEST (ALL 13 ROOT CATEGORIES)
-- Mathematical proof of zero vanilla hardcoding: cloning a vanilla Base.* item
-- under SynthMod.* with identical stats MUST produce 100% identical tags and $.
-- ============================================================================
local SYMMETRY_FIXTURES = {
    {
        label = "Food",
        itemId = "TinnedSoup",
        displayName = "Canned Soup",
        displayCategory = "Food",
        itemType = "Food",
        weight = 0.8,
        calories = 280,
        hungerChange = -0.30,
        daysFresh = 1000000,
        isFoodInstance = true,
    },
    {
        label = "Beverage",
        itemId = "SodaCan",
        displayName = "Pop",
        displayCategory = "Food",
        itemType = "Food",
        weight = 0.3,
        calories = 140,
        hungerChange = -0.05,
        daysFresh = 1000000,
        isFoodInstance = true,
    },
    {
        label = "Liquid",
        itemId = "GasCanFuel",
        displayName = "Gas Can",
        displayCategory = "Container",
        itemType = "Normal",
        weight = 2.0,
        canStoreWater = true,
        fluidCapacity = 10.0,
        isFluidContainer = true,
    },
    {
        label = "Medical",
        itemId = "AntibioticsPack",
        displayName = "Antibiotics",
        displayCategory = "FirstAid",
        itemType = "Normal",
        weight = 0.1,
    },
    {
        label = "Weapon",
        itemId = "TacticalCarbine",
        displayName = "Assault Rifle",
        displayCategory = "Weapon",
        itemType = "Weapon",
        weight = 3.5,
        minDamage = 1.2,
        maxDamage = 2.0,
        maxRange = 22.0,
        hitChance = 65,
        isRanged = true,
        isAimedFirearm = true,
        magazineType = "Base.556Clip",
        ammoType = "Base.556Bullets",
        isTwoHandWeapon = true,
    },
    {
        label = "Tool",
        itemId = "BallPeenHammer",
        displayName = "Hammer",
        displayCategory = "Tool",
        itemType = "Weapon",
        weight = 1.0,
        minDamage = 0.5,
        maxDamage = 1.0,
        maxRange = 1.1,
        scriptTags = { "Hammer" },
    },
    {
        label = "Clothing",
        itemId = "WinterParka",
        displayName = "Padded Jacket",
        displayCategory = "Clothing",
        itemType = "Clothing",
        bodyLocation = "Jacket",
        weight = 2.0,
        biteDefense = 20,
        scratchDefense = 30,
        insulation = 0.90,
        windResistance = 0.85,
    },
    {
        label = "Container",
        itemId = "FieldBackpack",
        displayName = "Hiking Backpack",
        displayCategory = "Container",
        itemType = "Container",
        weight = 1.5,
        capacity = 24,
        weightReduction = 78,
    },
    {
        label = "Electronics",
        itemId = "FieldRadio",
        displayName = "Walkie Talkie",
        displayCategory = "Communications",
        itemType = "Radio",
        weight = 0.6,
        deviceData = { transmitRange = 4000 },
    },
    {
        label = "Literature",
        itemId = "BookCarpentry3",
        displayName = "Carpentry Vol. 3",
        displayCategory = "SkillBook",
        itemType = "Literature",
        weight = 0.8,
        skillTrained = "Woodwork",
        maxLevelTrained = 6,
    },
    {
        label = "Resource",
        itemId = "SteelSheet",
        displayName = "Metal Sheet",
        displayCategory = "Material",
        itemType = "Normal",
        weight = 1.5,
    },
    {
        label = "Building",
        itemId = "WoodStoveUnit",
        displayName = "Antique Oven",
        displayCategory = "Furniture",
        itemType = "Moveable",
        weight = 20.0,
    },
    {
        label = "Misc",
        itemId = "SpiffoPlushie",
        displayName = "Spiffo Plush",
        displayCategory = "Junk",
        itemType = "Normal",
        weight = 0.2,
    },
}

for i = 1, #SYMMETRY_FIXTURES do
    local baseSpec = {}
    local modSpec = {}
    for k, v in pairs(SYMMETRY_FIXTURES[i]) do
        baseSpec[k] = v
        modSpec[k] = v
    end
    baseSpec.fullType = "Base." .. baseSpec.itemId
    baseSpec.sourceModId = "Vanilla"
    modSpec.fullType = "SynthMod." .. modSpec.itemId
    modSpec.sourceModId = "SynthMod"

    local vRes = evaluate(baseSpec)
    local mRes = evaluate(modSpec)

    T.equal(mRes.category, vRes.category,
        "Clone-Mod Symmetry category matches for " .. baseSpec.label)
    T.equal(mRes.primary, vRes.primary,
        "Clone-Mod Symmetry primary matches for " .. baseSpec.label)
    T.equal(tagSetKey(mRes.tags), tagSetKey(vRes.tags),
        "Clone-Mod Symmetry 7-axis tags identical for " .. baseSpec.label)
    T.equal(mRes.price, vRes.price,
        "Clone-Mod Symmetry $ price identical for " .. baseSpec.label)
end

-- ============================================================================
-- 2. 5-ARCHETYPE SYNTHETIC WORKSHOP MOD STRESS SUITE
-- ============================================================================

-- (a) Improvised pipe-shotgun & scrap-blade mod -> Craft.Improvised + input cap
local pipeShotgun = evaluate({
    fullType = "ScrapArms.PipeShotgun",
    displayName = "Improvised Pipe Shotgun",
    displayCategory = "Weapon",
    itemType = "Weapon",
    sourceModId = "ScrapArms",
    weight = 3.2,
    minDamage = 0.8,
    maxDamage = 1.4,
    maxRange = 8.0,
    isRanged = true,
    isAimedFirearm = true,
    ammoType = "Base.ShotgunShells",
    isCraftRecipeProduct = true,
    canSpawnAsLoot = false,
})
T.truthy(hasTag(pipeShotgun.tags, "Craft.Improvised"),
    "Synthetic mod (a): Pipe Shotgun gets Craft.Improvised")
T.truthy(hasTag(pipeShotgun.tags, "FireMode.Single"),
    "Synthetic mod (a): Pipe Shotgun gets FireMode.Single")

local scrapBlade = evaluate({
    fullType = "ScrapArms.ScrapBlade",
    displayName = "Improvised Scrap Blade",
    displayCategory = "WeaponCrafted",
    itemType = "Weapon",
    sourceModId = "ScrapArms",
    weight = 1.4,
    minDamage = 0.5,
    maxDamage = 1.0,
    maxRange = 1.1,
    isCraftRecipeProduct = true,
    canSpawnAsLoot = false,
})
T.truthy(hasTag(scrapBlade.tags, "Craft.Improvised"),
    "Synthetic mod (a): Scrap Blade gets Craft.Improvised")
T.truthy(scrapBlade.price < 120,
    "Synthetic mod (a): Scrap Blade stays in grounded improvised melee range")

-- (b) OP Military .50 BMG rifle mod -> Craft.Military, scales smoothly past
--     vanilla ceiling without compressing vanilla pistol
local vanillaPistol = evaluate({
    fullType = "Base.CivilianPistol",
    displayName = "9mm Pistol",
    displayCategory = "Weapon",
    itemType = "Weapon",
    sourceModId = "Vanilla",
    weight = 1.1,
    minDamage = 0.6,
    maxDamage = 1.0,
    maxRange = 11.0,
    hitChance = 50,
    isRanged = true,
    isAimedFirearm = true,
    magazineType = "Base.9mmClip",
    ammoType = "Base.Bullets9mm",
})
local opBarrett = evaluate({
    fullType = "HeavyMil.Barrett50BMG",
    displayName = "Military .50 BMG Anti-Materiel Rifle",
    displayCategory = "Weapon",
    itemType = "Weapon",
    sourceModId = "HeavyMil",
    weight = 11.5,
    minDamage = 5.0,
    maxDamage = 8.0,
    maxRange = 45.0,
    hitChance = 90,
    isRanged = true,
    isAimedFirearm = true,
    isTwoHandWeapon = true,
    magazineType = "HeavyMil.50BMGMag",
    ammoType = "HeavyMil.50BMGBullets",
})
T.truthy(hasTag(opBarrett.tags, "Craft.Military"),
    "Synthetic mod (b): OP .50 BMG rifle gets Craft.Military")
T.truthy(hasTag(opBarrett.tags, "Tier.5"),
    "Synthetic mod (b): OP .50 BMG rifle scales into Tier.5")
T.truthy(opBarrett.price > vanillaPistol.price * 2.5,
    string.format("Synthetic mod (b): OP .50 BMG ($%s, %s) scales well above vanilla handgun ($%s, %s)",
        tostring(opBarrett.price), tostring(opBarrett.primary),
        tostring(vanillaPistol.price), tostring(vanillaPistol.primary)))
T.truthy(vanillaPistol.price >= 180 and vanillaPistol.price <= 700,
    "Synthetic mod (b): vanilla handgun stays un-compressed in grounded band")

-- (c) Plushie/cosmetic mod -> Trade.Novelty, low price
local plushie = evaluate({
    fullType = "PlushMod.MegaPlushie",
    displayName = "Cute Collector Plushie",
    displayCategory = "Junk",
    itemType = "Normal",
    sourceModId = "PlushMod",
    weight = 0.2,
})
T.truthy(hasTag(plushie.tags, "Trade.Novelty"),
    "Synthetic mod (c): Plushie gets Trade.Novelty")
T.truthy(plushie.price <= 20,
    "Synthetic mod (c): Plushie stays low-priced")

-- (d) Lua-spawned mod with zero loot-table entries -> capability rarity fallback
local luaSpawnedRifle = evaluate({
    fullType = "LuaSpawnMod.TacticalAssaultCarbine",
    displayName = "Tactical Select-Fire Rifle",
    displayCategory = "Weapon",
    itemType = "Weapon",
    sourceModId = "LuaSpawnMod",
    weight = 3.4,
    minDamage = 1.4,
    maxDamage = 2.2,
    maxRange = 24.0,
    hitChance = 70,
    isRanged = true,
    isAimedFirearm = true,
    isTwoHandWeapon = true,
    magazineType = "LuaSpawnMod.Mag",
    ammoType = "Base.556Bullets",
    canSpawnAsLoot = false,
})
T.truthy(hasTag(luaSpawnedRifle.tags, "Rarity.Rare") or hasTag(luaSpawnedRifle.tags, "Rarity.UltraRare"),
    "Synthetic mod (d): Lua-spawned military rifle still gets Rare/UltraRare via capability fallback")

-- (e) Multi-output bundle conservation via live MS_TransformPricing
local origPropReader = MarketSense.PropertyReader
local origCalcDetails = Pricing.calculateDetails
local origModifiers = MarketSense.MarketModifiers
MarketSense.PropertyReader = {
    buildContext = function(fullType)
        return { fullType = fullType, item = { id = fullType } }
    end,
}
MarketSense.MarketModifiers = {
    apply = function(_, _, rawVal) return rawVal, {} end,
}
Pricing.calculateDetails = function(childCtx)
    return {
        fullType = childCtx.fullType,
        rawScore = 2,
        intrinsicDollarPrice = 2,
        price = 2,
        category = "Material",
        primary = "Hardware",
    }
end
local bundleDetails = {
    yieldResolution = {
        status = "resolved",
        outputs = {
            { fullType = "ExploitMod.SingleNail", quantity = 100, chance = 1.0, resolution = "exact" },
        },
    },
}
local bundleScore, bundleMeta = TransformPricing.evaluate({ fullType = "ExploitMod.NailsBoxClone" }, bundleDetails, {})
MarketSense.PropertyReader = origPropReader
Pricing.calculateDetails = origCalcDetails
MarketSense.MarketModifiers = origModifiers
T.truthy(bundleScore ~= nil and bundleMeta and bundleMeta.mode == "multi_output_bundle",
    "Synthetic mod (e): TransformPricing values multi-output bundle deterministically")
T.equal(bundleDetails._conservedBundlePrice, 144,
    "Synthetic mod (e): TransformPricing enforces exact 0.72x large-bundle dollar conservation (100 * $2 * 0.72 = $144)")

-- ============================================================================
-- 3. MOD ORIGIN RESOLVER & origin:<modname> FILTERING TEST
-- ============================================================================
local sampleItems = {
    ["Base.CivilianPistol"] = {
        fullType = "Base.CivilianPistol",
        sourceModId = "Vanilla",
        originName = "Vanilla",
        category = "Weapon",
        price = vanillaPistol.price,
        tags = vanillaPistol.tags,
        availability = "obtainable",
    },
    ["ScrapArms.ScrapBlade"] = {
        fullType = "ScrapArms.ScrapBlade",
        sourceModId = "ScrapArms",
        originName = "ScrapArms",
        category = "Weapon",
        price = scrapBlade.price,
        tags = scrapBlade.tags,
        availability = "obtainable",
    },
    ["PlushMod.MegaPlushie"] = {
        fullType = "PlushMod.MegaPlushie",
        sourceModId = "PlushMod",
        originName = "PlushMod",
        category = "Misc",
        price = plushie.price,
        tags = plushie.tags,
        availability = "obtainable",
    },
}
local modsSummary = ModOrigin.buildModSummaryTable(sampleItems)
T.truthy(modsSummary["Vanilla"] ~= nil and modsSummary["Vanilla"].itemCount == 1,
    "ModOriginResolver discovers Vanilla summary")
T.truthy(modsSummary["ScrapArms"] ~= nil and modsSummary["ScrapArms"].improvisedCount == 1,
    "ModOriginResolver tracks ScrapArms improvised count")
T.truthy(modsSummary["PlushMod"] ~= nil and modsSummary["PlushMod"].noveltyCount == 1,
    "ModOriginResolver tracks PlushMod novelty count")

local qModded = DebugQuery.parseSearchQuery("origin:modded")
T.truthy(DebugQuery.matchesSearchQuery(sampleItems["ScrapArms.ScrapBlade"], qModded) == true,
    "origin:modded matches ScrapArms item")
T.truthy(DebugQuery.matchesSearchQuery(sampleItems["Base.CivilianPistol"], qModded) == false,
    "origin:modded excludes Vanilla item")

local qSpecific = DebugQuery.parseSearchQuery("origin:plushmod trade:novelty")
T.truthy(DebugQuery.matchesSearchQuery(sampleItems["PlushMod.MegaPlushie"], qSpecific) == true,
    "composable origin:plushmod + trade:novelty matches PlushMod item")
T.truthy(DebugQuery.matchesSearchQuery(sampleItems["ScrapArms.ScrapBlade"], qSpecific) == false,
    "composable origin:plushmod + trade:novelty excludes ScrapArms item")

-- ============================================================================
-- 4. O(1) HOT-PATH GetPrice PERFORMANCE GATE
-- ============================================================================
local Reg = MarketSense.ItemsRegistry
if Reg and type(Reg.state) == "table" then
    Reg.state.catalog = { items = sampleItems, mods = modsSummary }
    Reg.state.loaded = true
    Reg.state.dirty = false
end
local t0 = os.clock()
local acc = 0
for _ = 1, 5000 do
    acc = acc + (tonumber(MarketSense.GetPrice("Base.CivilianPistol")) or 0)
end
local elapsedMs = (os.clock() - t0) * 1000.0
local msPerCall = elapsedMs / 5000.0
T.truthy(acc > 0, "GetPrice hot-path returns positive prices")
T.truthy(msPerCall < 0.05,
    string.format("GetPrice stays O(1) fast (%.5f ms/call < 0.05 ms/call)", msPerCall))

if Config.pricing then
    Config.pricing.variationEnabled = prevVariation
end

T.finish("clone_mod_symmetry_and_synthetic_mods_test")
