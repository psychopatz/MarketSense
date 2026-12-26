-- PZS1 Save/Load Round-Trip Parity CI Test
-- Proves that encoding items into catalog.{a,b}.bin and reloading them via
-- cacheOnly = true produces the EXACT same final $ price and tags as live
-- in-memory evaluation (preventing regressions like conserved bundles or
-- infrastructure fixtures dropping flags on cache reload).

local T = require "tests/support/test"
T.addPackagePaths()

_G.unpack = _G.unpack or table.unpack

local MemBackend = require "PsychopatzCore/Storage/PsychopatzStorageMemoryBackend"
local Backend = require "PsychopatzCore/Storage/PsychopatzStorageBackend"
local StoreManager = require "PsychopatzCore/Storage/PsychopatzStoreManager"

local Shared = assert(T.load("MarketSense/ItemsRegistry/MS_ItemsRegistry_Shared.lua"))
local IO = assert(T.load("MarketSense/ItemsRegistry/MS_ItemsRegistry_IO.lua"))
local Build = assert(T.load("MarketSense/ItemsRegistry/MS_ItemsRegistry_Build.lua"))
local Catalog = assert(T.load("MarketSense/ItemsRegistry/MS_ItemsRegistry_RuntimeCatalog.lua"))
local AutoTag = assert(T.load("MarketSense/MS_AutoTag.lua"))
local Pricing = assert(T.load("MarketSense/MS_Pricing.lua"))
local ContextModel = assert(T.load("MarketSense/MS_PropertyReader_ContextModel.lua"))
local Config = MarketSense.ItemRuntimeConfig

local prevVariation = Config.pricing and Config.pricing.variationEnabled
if Config.pricing then
    Config.pricing.variationEnabled = false
end

-- Mount in-memory storage backend for PZS1 round-trip
local mem = MemBackend.new()
Backend.setOverride(mem)
if type(StoreManager.reset) == "function" then StoreManager.reset() end

local function makeCtx(spec)
    local ft = tostring(spec.fullType)
    local modName, itemId = string.match(ft, "^([^%.]+)%.(.+)$")
    modName = modName or "Base"
    itemId = itemId or ft
    local ctx = {
        fullType = ft,
        fullLower = string.lower(ft),
        moduleName = modName,
        id = itemId,
        typeName = itemId,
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
        condition = spec.conditionMax or 10,
        conditionRatio = 1.0,
        conditionLowerChance = spec.conditionLowerChance or 15,
        minDamage = spec.minDamage,
        maxDamage = spec.maxDamage,
        maxRange = spec.maxRange,
        hitChance = spec.hitChance,
        isRanged = spec.isRanged,
        isAimedFirearm = spec.isAimedFirearm,
        ammoType = spec.ammoType,
        magazineType = spec.magazineType,
        biteDefense = spec.biteDefense,
        scratchDefense = spec.scratchDefense,
        bulletDefense = spec.bulletDefense,
        bodyLocation = spec.bodyLocation,
        bodyLocationLower = string.lower(spec.bodyLocation or ""),
        capacity = spec.capacity,
        weightReduction = spec.weightReduction,
        isActualLiquid = spec.isActualLiquid,
        isFluidContainer = spec.isFluidContainer,
        fluidType = spec.fluidType,
        fluidTypeLower = string.lower(spec.fluidType or ""),
        fluidTypeStringLower = string.lower(spec.fluidType or ""),
        fluidCategoryLower = string.lower(spec.fluidCategory or ""),
        fluidAmount = spec.fluidAmount,
        fluidCapacity = spec.fluidCapacity,
        fluidPrimaryAmount = spec.fluidAmount,
        fluidFilledRatio = spec.fluidFilledRatio,
        itemTypeToken = string.lower(spec.itemType or "Normal"),
        tags = spec.scriptTags or {},
    }
    ctx.tokens = ContextModel.buildTokens(itemId, ctx.displayName)
    return ctx
end

local FIXTURES = {
    -- Infrastructure fixtures (must keep Building.Infrastructure band across cache load)
    {
        fullType = "Base.Generator",
        displayName = "Generator",
        displayCategory = "Electronics",
        itemType = "Normal",
        weight = 40.0,
    },
    {
        fullType = "Base.Mov_ConcreteMixer",
        displayName = "Concrete Mixer",
        displayCategory = "Furniture",
        itemType = "Moveable",
        weight = 35.0,
    },
    -- Car battery (must keep Electronics.CarBattery band across cache load)
    {
        fullType = "Base.CarBattery1",
        displayName = "Car Battery",
        displayCategory = "VehicleMaintenance",
        itemType = "Normal",
        weight = 10.0,
    },
    -- Armored clothing by slot coverage
    {
        fullType = "Base.Vest_BulletArmy",
        displayName = "Military Bulletproof Vest",
        displayCategory = "Clothing",
        itemType = "Clothing",
        bodyLocation = "TorsoExtraVest",
        weight = 5.0,
        biteDefense = 30,
        scratchDefense = 55,
        bulletDefense = 100,
    },
    {
        fullType = "Base.Vambrace_BodyArmour_Left_Army",
        displayName = "Military Forearm Guard",
        displayCategory = "Clothing",
        itemType = "Clothing",
        bodyLocation = "ForeArm_L",
        weight = 1.0,
        biteDefense = 60,
        scratchDefense = 80,
        bulletDefense = 50,
    },
    -- Modded collared shirt (must NOT get Trade.Novelty)
    {
        fullType = "DesertCargo.Shirt_FlannelBlackWatch_Third",
        displayName = "Flannel Collared Shirt",
        displayCategory = "Clothing",
        itemType = "Clothing",
        bodyLocation = "Shirt",
        sourceModId = "DesertCargo",
        weight = 0.5,
    },
    -- Conserved bundle (must keep conserved dollar price without re-curving)
    {
        fullType = "Base.ShotgunShellsBox",
        displayName = "Box of Shotgun Shells",
        displayCategory = "Ammo",
        itemType = "Normal",
        weight = 0.8,
        conservedBundleDollar = 66,
    },
    -- Filled alcohol bottles (must NOT collapse to $5 1-to-1 replacement)
    {
        fullType = "Base.Wine",
        displayName = "White Wine",
        displayCategory = "Food",
        itemType = "Normal",
        weight = 1.0,
        isActualLiquid = true,
        isFluidContainer = true,
        fluidType = "Wine",
        fluidCategory = "Alcoholic",
        fluidAmount = 0.75,
        fluidCapacity = 0.75,
        fluidFilledRatio = 1.0,
    },
    {
        fullType = "Base.Whiskey",
        displayName = "Bourbon",
        displayCategory = "Food",
        itemType = "Normal",
        weight = 1.0,
        isActualLiquid = true,
        isFluidContainer = true,
        fluidType = "Whiskey",
        fluidCategory = "Alcoholic",
        fluidAmount = 0.75,
        fluidCapacity = 0.75,
        fluidFilledRatio = 1.0,
    },
    -- Apocalypse bulk bundles (must keep exact conserved prices across PZS1)
    {
        fullType = "Base.WineRed_Boxed",
        displayName = "Box of Red Wine",
        displayCategory = "Food",
        itemType = "Normal",
        weight = 6.0,
        conservedBundleDollar = 190,
    },
    {
        fullType = "Base.NailsBox",
        displayName = "Box of Nails",
        displayCategory = "Material",
        itemType = "Normal",
        weight = 0.3,
        conservedBundleDollar = 57,
    },
    {
        fullType = "Base.CigarettePack",
        displayName = "Cigarette Pack",
        displayCategory = "Junk",
        itemType = "Normal",
        weight = 0.05,
        conservedBundleDollar = 28,
    },
    {
        fullType = "Base.AdhesiveBandageBox",
        displayName = "Box of Adhesive Bandages",
        displayCategory = "FirstAid",
        itemType = "Normal",
        weight = 0.2,
        conservedBundleDollar = 69,
    },
    -- Functional survival gear with Spiffo / Memento tag (must be Building, NOT Memento/Novelty)
    {
        fullType = "Base.SleepingBag_Spiffo_Packed",
        displayName = "Sleeping Bag - Spiffo (Packed)",
        displayCategory = "Camping",
        itemType = "Normal",
        weight = 2.0,
        scriptTags = { "IsMemento" },
    },
    -- Hydration backpack (must be Container, NOT Liquid > Water)
    {
        fullType = "Base.Bag_HydrationBackpack",
        displayName = "Hydration Backpack",
        displayCategory = "Bag",
        itemType = "Container",
        capacity = 14,
        weightReduction = 70,
        weight = 1.5,
        isActualLiquid = true,
        isFluidContainer = true,
        fluidType = "Water",
        fluidAmount = 2.0,
        fluidCapacity = 2.0,
        fluidFilledRatio = 1.0,
    },
}

local generated = {}
local livePrices = {}
for i = 1, #FIXTURES do
    local spec = FIXTURES[i]
    local ctx = makeCtx(spec)
    local tagInfo = AutoTag.generate(ctx)
    local snapshot = Pricing.calculateIntrinsicSnapshot(ctx, false, nil, { tagInfo = tagInfo })
    if spec.conservedBundleDollar then
        snapshot.intrinsicScore = spec.conservedBundleDollar
        snapshot.basePrice = spec.conservedBundleDollar
        snapshot.isConservedBundle = true
    end
    local liveFinal = Pricing.finalizeIntrinsicSnapshot(snapshot, false, { context = ctx })
    livePrices[ctx.fullType] = liveFinal.price

    local primary = Shared.getPrimaryTag(snapshot.tags)
    local fileEntry = Shared.toFileEntry(primary, snapshot.tags)
    generated[ctx.fullType] = {
        item = ctx.fullType,
        intrinsicScore = snapshot.intrinsicScore,
        basePrice = snapshot.intrinsicScore,
        rawScore = snapshot.rawScore,
        tags = snapshot.tags,
        stockRange = snapshot.stockRange or { min = 1, max = 4 },
        origin = ctx.sourceModId,
        root = fileEntry.root,
        category = snapshot.category,
        subcategory = snapshot.subcategory,
        leaf = snapshot.leaf,
        primary = primary,
        primaryPrefix = fileEntry.primaryPrefix,
        vesselPricing = snapshot.vesselPricing,
        isActualLiquid = snapshot.isActualLiquid == true,
        foodState = snapshot.foodState,
        isConservedBundle = snapshot.isConservedBundle == true,
        path = fileEntry.path,
    }
end

local activeState = {
    activeModsHash = "roundtrip-test",
    activeMods = { "DesertCargo" },
    activeModSet = { Vanilla = true, DesertCargo = true },
    gameVersion = "42.23.0",
}

local grouped = Build.groupForWrite(generated)
local written = Build.writeCatalog(grouped, activeState, "roundtrip-manifest")
T.truthy(type(written) == "table" and written.itemTotal == #FIXTURES,
    "PZS1 catalog shard wrote all fixtures")

local decoded, status = IO.loadCatalog()
T.truthy(type(decoded) == "table" and decoded.itemTotal == #FIXTURES,
    "PZS1 catalog shard decoded cleanly (" .. tostring(status) .. ")")

local populated = Catalog.populateCatalog(decoded, activeState, { cacheOnly = true })
T.equal(populated.total, #FIXTURES, "cacheOnly populateCatalog restored all fixtures")

for i = 1, #FIXTURES do
    local ft = FIXTURES[i].fullType
    local cached = populated.items[ft]
    T.truthy(cached ~= nil, "cached entry exists for " .. ft)
    T.equal(cached.price, livePrices[ft],
        string.format("PZS1 round-trip price parity for %s (live=$%s cache=$%s)",
            ft, tostring(livePrices[ft]), tostring(cached.price)))
end

-- Verify specific structural invariants survived round-trip
T.truthy(populated.items["Base.Generator"].price >= 200,
    "Generator retains Infrastructure price across PZS1 round-trip")
T.equal(populated.items["Base.ShotgunShellsBox"].price, 66,
    "ShotgunShellsBox retains exact conserved bundle price across PZS1 round-trip")
T.truthy(populated.items["Base.CarBattery1"].price >= 50,
    "CarBattery1 retains heavy battery price across PZS1 round-trip")
T.truthy(populated.items["Base.Vambrace_BodyArmour_Left_Army"].price < populated.items["Base.Vest_BulletArmy"].price,
    "Armored limb stays cheaper than armored torso vest across PZS1 round-trip")

local flannelTags = populated.items["DesertCargo.Shirt_FlannelBlackWatch_Third"].tags or {}
local hasNovelty = false
for j = 1, #flannelTags do
    if flannelTags[j] == "Trade.Novelty" then hasNovelty = true end
end
T.equal(hasNovelty, false, "Modded collared flannel shirt does NOT get Trade.Novelty")

-- Verify apocalypse alcohol, bundle, sleeping bag, and hydration backpack invariants
T.truthy(populated.items["Base.Wine"].price >= 15,
    "Filled Wine bottle prices above $15 across PZS1 round-trip")
T.truthy(populated.items["Base.Whiskey"].price >= 25,
    "Filled Whiskey bottle prices above $25 across PZS1 round-trip")
T.equal(populated.items["Base.WineRed_Boxed"].price, 190,
    "WineRed_Boxed retains exact conserved bundle price across PZS1 round-trip")
T.equal(populated.items["Base.NailsBox"].price, 57,
    "NailsBox retains exact conserved bundle price across PZS1 round-trip")
T.equal(populated.items["Base.CigarettePack"].price, 28,
    "CigarettePack retains exact conserved bundle price across PZS1 round-trip")
T.equal(populated.items["Base.AdhesiveBandageBox"].price, 69,
    "AdhesiveBandageBox retains exact conserved bundle price across PZS1 round-trip")
T.equal(populated.items["Base.SleepingBag_Spiffo_Packed"].category, "Building",
    "SleepingBag_Spiffo_Packed classifies under Building, not Misc > Memento")
local bagTags = populated.items["Base.SleepingBag_Spiffo_Packed"].tags or {}
local bagHasNovelty = false
for j = 1, #bagTags do
    if bagTags[j] == "Trade.Novelty" then bagHasNovelty = true end
end
T.equal(bagHasNovelty, false, "SleepingBag_Spiffo_Packed does NOT get Trade.Novelty")
T.equal(populated.items["Base.Bag_HydrationBackpack"].category, "Container",
    "Bag_HydrationBackpack classifies under Container, not Liquid")

-- Verify ctx.tokens CamelCase tokenizer directly
local tok = ContextModel.buildTokens("BookMechanic4", "357 Magnum")
T.equal(tok["book"], true, "CamelCase token 'book' extracted")
T.equal(tok["mechanic"], true, "CamelCase token 'mechanic' extracted")
T.equal(tok["magnum"], true, "Word token 'magnum' extracted")
T.equal(tok["c4"], nil, "'BookMechanic4' does NOT produce 'c4' token")
T.equal(tok["mag"], nil, "'Magnum' does NOT produce 'mag' token")

Backend.setOverride(nil)
if Config.pricing then
    Config.pricing.variationEnabled = prevVariation
end

T.finish("pzs1_roundtrip_parity_test")
