-- MS_LeafCurves.lua
-- Stage 2: Hierarchical Leaf -> Subcategory -> Category asymptotic pricing curves
-- anchored to K_vanilla on the Grounded 1993 Kentucky Survival Economy Scale.
--
-- Formula:
--   ratio = S / K_vanilla
--   BasePrice = Floor + (Ceiling - Floor) * (S / (S + K_vanilla))^gamma
--   If ratio > 2.5 (OP modded gear beyond vanilla ceiling):
--     BasePrice = BasePrice * (1 + 0.35 * ln(1 + (ratio - 2.5)))
--   IntrinsicPrice = BasePrice * M_craft * M_rarity * M_trade
--
-- Zero hardcoded item IDs. Re-anchors Tier.1..Tier.5 strictly from S / K_vanilla.

local TierFilter = require "MarketSense/signatures/TagFilters/MS_filter_Tier"
local UsageGraph = require "MarketSense/Pricing/MS_UsageGraph"

MarketSense = MarketSense or {}
MarketSense.LeafCurves = MarketSense.LeafCurves or {}

local Curves = MarketSense.LeafCurves

-- Category-level fallback curves (Grounded 1993 Kentucky Survival Scale)
Curves.CATEGORIES = {
    Food        = { min = 2,   max = 32,   kVanilla = 55, gamma = 0.85 },
    Beverage    = { min = 2,   max = 28,   kVanilla = 18, gamma = 0.85 },
    Liquid      = { min = 2,   max = 38,   kVanilla = 18, gamma = 0.85 },
    Medical     = { min = 2,   max = 135,  kVanilla = 34, gamma = 0.90 },
    Weapon      = { min = 12,  max = 320,  kVanilla = 30, gamma = 0.90 },
    Tool        = { min = 4,   max = 145,  kVanilla = 26, gamma = 0.85 },
    Clothing    = { min = 6,   max = 38,   kVanilla = 22, gamma = 0.85 },
    Container   = { min = 4,   max = 95,   kVanilla = 24, gamma = 0.85 },
    Electronics = { min = 6,   max = 240,  kVanilla = 26, gamma = 0.85 },
    Literature  = { min = 2,   max = 18,   kVanilla = 22, gamma = 0.85 },
    Resource    = { min = 1.5, max = 52,   kVanilla = 20, gamma = 0.85 },
    Building    = { min = 4,   max = 95,   kVanilla = 24, gamma = 0.85 },
    Misc        = { min = 1.5, max = 36,   kVanilla = 18, gamma = 0.85 },
}

-- Subcategory-level curves (override Category)
Curves.SUBCATEGORIES = {
    ["Food.NonPerishable"]    = { min = 1.5, max = 56,   kVanilla = 75, gamma = 1.15 },
    ["Food.Perishable"]       = { min = 1.5, max = 52,   kVanilla = 72, gamma = 1.15 },
    ["Beverage.Alcohol"]      = { min = 12,  max = 68,   kVanilla = 18, gamma = 0.85 },
    ["Liquid.Water"]          = { min = 2,   max = 22,   kVanilla = 18, gamma = 0.85 },
    ["Liquid.Fuel"]           = { min = 10,  max = 85,   kVanilla = 18, gamma = 0.85 },
    ["Liquid.Alcohol"]        = { min = 16,  max = 72,   kVanilla = 22, gamma = 0.85 },
    ["Medical.FirstAid"]      = { min = 0.50, max = 165, kVanilla = 36, gamma = 0.90 },
    ["Weapon.Ranged"]         = { min = 220, max = 1450, kVanilla = 42, gamma = 0.90 },
    ["Weapon.Ammo"]           = { min = 1,   max = 6,    kVanilla = 12, gamma = 0.85 },
    ["Weapon.Part"]           = { min = 15,  max = 210,  kVanilla = 22, gamma = 0.85 },
    ["Weapon.Melee"]          = { min = 14,  max = 340,  kVanilla = 28, gamma = 0.90 },
    ["Container.Bag"]         = { min = 18,  max = 140,  kVanilla = 28, gamma = 0.88 },
    ["Literature.SkillBook"]  = { min = 22,  max = 145,  kVanilla = 22, gamma = 0.85 },
    ["Literature.Recipe"]     = { min = 45,  max = 310,  kVanilla = 24, gamma = 0.85 },
    ["Resource.Fuel"]         = { min = 5,   max = 75,   kVanilla = 18, gamma = 0.85 },
    ["Resource.Hardware"]     = { min = 1,   max = 18,   kVanilla = 14, gamma = 0.85 },
    ["Resource.Material"]     = { min = 2,   max = 55,   kVanilla = 18, gamma = 0.85 },
    ["Building.Survival"]     = { min = 25,  max = 320,  kVanilla = 24, gamma = 0.88 },
    ["Building.Gardening"]    = { min = 3,   max = 32,   kVanilla = 16, gamma = 0.85 },
}

-- Leaf / Primary-level curves (highest specificity)
Curves.LEAVES = {
    FirearmHandgun       = { min = 160, max = 520,  kVanilla = 38, gamma = 0.90 },
    FirearmPistol        = { min = 160, max = 520,  kVanilla = 38, gamma = 0.90 },
    FirearmRevolver      = { min = 150, max = 480,  kVanilla = 36, gamma = 0.90 },
    FirearmShotgun       = { min = 300, max = 950,  kVanilla = 44, gamma = 0.90 },
    FirearmRifle         = { min = 380, max = 1350, kVanilla = 48, gamma = 0.90 },
    FirearmAssaultRifle  = { min = 850, max = 1850, kVanilla = 54, gamma = 0.90 },
    FirearmSMG           = { min = 560, max = 1450, kVanilla = 48, gamma = 0.90 },
    FirearmSniper        = { min = 800, max = 1950, kVanilla = 54, gamma = 0.90 },
    WeaponPart           = { min = 14,  max = 190,  kVanilla = 24, gamma = 0.85 },
    WeaponImprovised     = { min = 6,   max = 75,   kVanilla = 22, gamma = 0.85 },
    WeaponLongBlade      = { min = 32,  max = 420,  kVanilla = 32, gamma = 0.90 },
    WeaponAxe            = { min = 26,  max = 290,  kVanilla = 30, gamma = 0.90 },
    Ammo                 = { min = 0.6, max = 5.0,  kVanilla = 14, gamma = 0.85 },
    AmmoBullets          = { min = 0.6, max = 5.0,  kVanilla = 14, gamma = 0.85 },
    AmmoMag              = { min = 14,  max = 75,   kVanilla = 20, gamma = 0.85 },
    MaterialHardware     = { min = 0.25, max = 1.8, kVanilla = 22, gamma = 0.85 },
    MaterialWood         = { min = 2.5, max = 14,   kVanilla = 16, gamma = 0.85 },
    MaterialStone        = { min = 2.0, max = 12,   kVanilla = 16, gamma = 0.85 },
    MaterialTailoring    = { min = 1.5, max = 16,   kVanilla = 18, gamma = 0.85 },
    MaterialMetalworking = { min = 8,   max = 58,   kVanilla = 22, gamma = 0.85 },
    ToolSmoking          = { min = 0.55, max = 4.0, kVanilla = 20, gamma = 0.85 },
    ToolTailoring        = { min = 2,   max = 18,   kVanilla = 22, gamma = 0.85 },
    Smoking              = { min = 0.55, max = 4.0, kVanilla = 20, gamma = 0.85 },
    Cooking              = { min = 2,   max = 22,   kVanilla = 18, gamma = 0.85 },
    Cutlery              = { min = 2,   max = 14,   kVanilla = 16, gamma = 0.85 },
    ElectronicsBattery   = { min = 3,   max = 22,   kVanilla = 20, gamma = 0.85 },
    ElectronicsLight     = { min = 2,   max = 18,   kVanilla = 20, gamma = 0.85 },
    LiteratureSkillBook  = { min = 22,  max = 135,  kVanilla = 24, gamma = 0.85 },
    SkillBook            = { min = 22,  max = 135,  kVanilla = 24, gamma = 0.85 },
    LiteratureRecipe     = { min = 45,  max = 280,  kVanilla = 26, gamma = 0.85 },
    LiteratureOrJunk     = { min = 2,   max = 10,   kVanilla = 14, gamma = 0.85 },
    LiteratureFlier      = { min = 2,   max = 8,    kVanilla = 14, gamma = 0.85 },
    ContainerBagBackpack = { min = 65,  max = 480,  kVanilla = 34, gamma = 0.90 },
    ContainerBagDuffel   = { min = 45,  max = 240,  kVanilla = 28, gamma = 0.88 },
    ContainerBagSatchel  = { min = 30,  max = 155,  kVanilla = 24, gamma = 0.88 },
    ContainerBagFanny    = { min = 18,  max = 90,   kVanilla = 20, gamma = 0.85 },
    ContainerBagUtility  = { min = 2,   max = 28,   kVanilla = 20, gamma = 0.85 },
    ContainerBag         = { min = 18,  max = 140,  kVanilla = 28, gamma = 0.88 },
    LiquidBeer           = { min = 4,   max = 22,   kVanilla = 18, gamma = 0.85 },
    Beer                 = { min = 4,   max = 22,   kVanilla = 18, gamma = 0.85 },
    LiquidWine           = { min = 14,  max = 72,   kVanilla = 18, gamma = 0.85 },
    Wine                 = { min = 14,  max = 72,   kVanilla = 18, gamma = 0.85 },
    MiscFishing          = { min = 1.0, max = 34,   kVanilla = 18, gamma = 0.85 },
    MiscFire             = { min = 1.5, max = 26,   kVanilla = 18, gamma = 0.85 },
    ContainerLiquid      = { min = 1.5, max = 16,   kVanilla = 18, gamma = 0.85 },
    ContainerMedicalKit  = { min = 45,  max = 175,  kVanilla = 24, gamma = 0.88 },
    Memento              = { min = 2,   max = 28,   kVanilla = 16, gamma = 0.85 },
}

-- Special structural overrides (armored clothing by ballistic vs melee & slot coverage, infrastructure, batteries, hardware tools)
Curves.ARMORED_CLOTHING = { min = 210, max = 660, kVanilla = 32, gamma = 0.90 }
Curves.ARMORED_MELEE_TORSO = { min = 55, max = 175, kVanilla = 32, gamma = 0.90 }
Curves.ARMORED_HEAD = { min = 100, max = 310, kVanilla = 32, gamma = 0.90 }
Curves.ARMORED_LIMB = { min = 40, max = 145, kVanilla = 32, gamma = 0.90 }
Curves.WINTER_RAIN_CLOTHING = { min = 28, max = 140, kVanilla = 24, gamma = 0.85 }
Curves.INFRASTRUCTURE_FIXTURE = { min = 240, max = 720, kVanilla = 26, gamma = 0.88 }
Curves.DOMESTIC_APPLIANCE = { min = 110, max = 310, kVanilla = 26, gamma = 0.88 }
Curves.WORN_VEHICLE_PART = { min = 8, max = 45, kVanilla = 24, gamma = 0.85 }
Curves.CAR_BATTERY = { min = 45, max = 135, kVanilla = 22, gamma = 0.85 }
Curves.HARDWARE_TOOL_WEAPON = { min = 12, max = 95, kVanilla = 32, gamma = 0.88 }
Curves.NOVELTY_TOY = { min = 0.25, max = 14, kVanilla = 20, gamma = 0.85 }

Curves.CRAFT_MULTIPLIERS = {
    ["Craft.Improvised"]   = 0.42,
    ["Craft.Handcrafted"]  = 0.78,
    ["Craft.Forged"]       = 0.95,
    ["Craft.Manufactured"] = 1.00,
    ["Craft.Military"]     = 1.38,
}

Curves.RARITY_MULTIPLIERS = {
    ["Rarity.Common"]    = 1.00,
    ["Rarity.Uncommon"]  = 1.15,
    ["Rarity.Rare"]      = 1.40,
    ["Rarity.UltraRare"] = 1.75,
}

local function hasTag(tags, target)
    for i = 1, #(tags or {}) do
        if tags[i] == target then return true end
    end
    return false
end

local function findTagWithPrefix(tags, prefix)
    local pLen = #prefix
    for i = 1, #(tags or {}) do
        local t = tostring(tags[i] or "")
        if string.sub(t, 1, pLen) == prefix then
            return t
        end
    end
    return nil
end

function Curves.resolveBand(details)
    details = details or {}
    local cat = tostring(details.category or "Misc")
    local sub = tostring(details.subcategory or "General")
    local leaf = tostring(details.leaf or "")
    local prim = tostring(details.primary or "")
    local tags = details.tags or {}

    -- Structural domain-scoped overrides (no item IDs!)
    local idL = string.lower(tostring(details.typeName or details.fullType or ""))
    local heur = details.priceHeuristic
    if cat == "Weapon" then
        if hasTag(tags, "Trade.Novelty") then
            return Curves.NOVELTY_TOY, "Weapon.NoveltyToy"
        end
        if (type(heur) == "table" and heur.isLowDamageUtensil == true)
            or leaf == "Cutlery"
        then
            return Curves.LEAVES.Cutlery, "Weapon.Cutlery"
        end
        if hasTag(tags, "Craft.Improvised") and prim == "WeaponLongBlade" then
            return Curves.LEAVES.WeaponImprovised, "Weapon.ImprovisedBlade"
        end
        if hasTag(tags, "Role.ToolCapable")
            and not hasTag(tags, "Craft.Forged")
            and prim ~= "WeaponAxe"
            and prim ~= "WeaponLongBlade"
            and string.find(idL, "sledge", 1, true) == nil
        then
            return Curves.HARDWARE_TOOL_WEAPON, "Weapon.HardwareTool"
        end
    end
    if cat == "Literature" and hasTag(tags, "Trade.Novelty") then
        return Curves.LEAVES.LiteratureOrJunk, "Literature.Novelty"
    end
    if cat == "Electronics" and string.find(idL, "carbattery", 1, true) ~= nil then
        return Curves.CAR_BATTERY, "Electronics.CarBattery"
    end
    if cat == "Tool" and string.sub(idL, 1, 3) == "old"
        and (sub == "Mechanics" or leaf == "Mechanics" or string.find(idL, "brake", 1, true) ~= nil or string.find(idL, "muffler", 1, true) ~= nil)
    then
        return Curves.WORN_VEHICLE_PART, "Tool.WornVehiclePart"
    end
    if cat == "Clothing" then
        if hasTag(tags, "Protection.Armored") then
            local bulletDef = type(heur) == "table" and tonumber(heur.bulletDefense) or 0
            local isBallistic = bulletDef >= 25
                or string.find(idL, "bullet", 1, true) ~= nil
                or string.find(idL, "kevlar", 1, true) ~= nil
                or string.find(idL, "ballistic", 1, true) ~= nil
                or string.find(idL, "swat", 1, true) ~= nil
                or string.find(idL, "riot", 1, true) ~= nil
            local isHeadArmor = leaf == "Head"
                or string.find(idL, "helmet", 1, true) ~= nil
                or string.find(idL, "hat_", 1, true) ~= nil
                or string.find(idL, "gasmask", 1, true) ~= nil
                or string.find(idL, "nbcmask", 1, true) ~= nil
            local isLimbArmor = leaf == "Arms" or leaf == "Legs" or leaf == "Neck"
                or leaf == "Hands" or leaf == "Underwear" or leaf == "Face"
                or string.find(idL, "vambrace", 1, true) ~= nil
                or string.find(idL, "greave", 1, true) ~= nil
                or string.find(idL, "shin", 1, true) ~= nil
                or string.find(idL, "kneepad", 1, true) ~= nil
                or string.find(idL, "elbowpad", 1, true) ~= nil
                or string.find(idL, "thigh", 1, true) ~= nil
                or string.find(idL, "shoulderpad", 1, true) ~= nil
                or string.find(idL, "gorget", 1, true) ~= nil
                or string.find(idL, "codpiece", 1, true) ~= nil
            if isHeadArmor then
                return Curves.ARMORED_HEAD, "Clothing.ArmoredHead"
            elseif isLimbArmor then
                return Curves.ARMORED_LIMB, "Clothing.ArmoredLimb"
            elseif not isBallistic then
                return Curves.ARMORED_MELEE_TORSO, "Clothing.ArmoredMelee"
            end
            return Curves.ARMORED_CLOTHING, "Clothing.Armored"
        elseif hasTag(tags, "Theme.Winter") or hasTag(tags, "Theme.Rain") then
            return Curves.WINTER_RAIN_CLOTHING, "Clothing.Weather"
        end
    end

    if (type(heur) == "table" and heur.isInfrastructure == true)
        or UsageGraph.isInfrastructureFixture(nil, details)
    then
        local isDomestic = string.find(idL, "bbq", 1, true) ~= nil
            or string.find(idL, "fridge", 1, true) ~= nil
            or string.find(idL, "grill", 1, true) ~= nil
            or string.find(idL, "oven", 1, true) ~= nil
            or string.find(idL, "microwave", 1, true) ~= nil
        if isDomestic then
            return Curves.DOMESTIC_APPLIANCE, "Building.DomesticAppliance"
        end
        return Curves.INFRASTRUCTURE_FIXTURE, "Building.Infrastructure"
    end

    if prim ~= "" and Curves.LEAVES[prim] then
        return Curves.LEAVES[prim], prim
    end
    if leaf ~= "" and Curves.LEAVES[leaf] and (leaf ~= "Ammo" or cat == "Weapon") then
        return Curves.LEAVES[leaf], leaf
    end
    local subKey = cat .. "." .. sub
    if Curves.SUBCATEGORIES[subKey] then
        return Curves.SUBCATEGORIES[subKey], subKey
    end
    return Curves.CATEGORIES[cat] or Curves.CATEGORIES.Misc, cat
end

function Curves.getCraftMultiplier(tags)
    local tag = findTagWithPrefix(tags, "Craft.")
    return (tag and Curves.CRAFT_MULTIPLIERS[tag]) or 1.00, tag or "Craft.Manufactured"
end

function Curves.getRarityMultiplier(tags, rareScale)
    local tag = findTagWithPrefix(tags, "Rarity.")
    local raw = (tag and Curves.RARITY_MULTIPLIERS[tag]) or 1.00
    local scale = tonumber(rareScale) or 1.0
    if raw > 1.0 and scale ~= 1.0 then
        raw = 1.0 + (raw - 1.0) * math.max(0, scale)
    end
    return raw, tag or "Rarity.Common"
end

function Curves.getTradeMultiplier(tags)
    local mult = 1.00
    if hasTag(tags, "Trade.Unsellable") then
        return 0.04
    end
    if hasTag(tags, "Trade.Novelty") then
        mult = mult * 0.55
    end
    if hasTag(tags, "Trade.Perishable") then
        mult = mult * 0.85
    end
    if hasTag(tags, "Trade.Luxury") then
        mult = mult * 2.40
    elseif hasTag(tags, "Trade.Specialty") then
        mult = mult * 1.10
    end
    return mult
end

-- Evaluate asymptotic curve for a raw mechanical score S.
-- Returns intrinsicDollarPrice, bandSummary.
function Curves.evaluate(score, details, rareScale)
    local band, bandKey = Curves.resolveBand(details)
    local floorV = math.max(0.25, tonumber(band.min) or 1)
    local ceilV = math.max(floorV, tonumber(band.max) or floorV)
    local kVanilla = math.max(0.1, tonumber(band.kVanilla) or 20)
    local gamma = math.max(0.25, math.min(2.0, tonumber(band.gamma) or 0.85))
    local s = math.max(0, tonumber(score) or 0)

    local ratio = s / kVanilla
    local progress = (s / (s + kVanilla)) ^ gamma
    local basePrice = floorV + (ceilV - floorV) * progress

    -- Smooth asymptotic tail beyond vanilla ceiling for OP modded gear
    if ratio > 2.5 then
        local tail = 1.0 + 0.35 * math.log(1.0 + (ratio - 2.5))
        basePrice = basePrice * tail
    end

    local tags = details and details.tags or {}
    local craftMult, craftTag = Curves.getCraftMultiplier(tags)
    local rarityMult, rarityTag = Curves.getRarityMultiplier(tags, rareScale)
    local tradeMult = Curves.getTradeMultiplier(tags)

    -- Re-anchor Tier.1..Tier.5 strictly from S / K_vanilla
    if type(details) == "table" and type(details.tags) == "table" then
        local tierTag = TierFilter.applyRatioToTags(details.tags, ratio)
        details.tier = tierTag and string.sub(tierTag, 6) or details.tier
        if type(details.expandedTags) == "table" then
            TierFilter.applyRatioToTags(details.expandedTags, ratio)
        end
    end

    local intrinsicPrice = math.max(0.25, basePrice * craftMult * rarityMult * tradeMult)
    if hasTag(tags, "Trade.Luxury") then
        local idL = string.lower(tostring(details and (details.typeName or details.fullType) or ""))
        if string.find(idL, "diamond", 1, true) ~= nil
            or string.find(idL, "emerald", 1, true) ~= nil
            or string.find(idL, "ruby", 1, true) ~= nil
            or string.find(idL, "sapphire", 1, true) ~= nil
            or string.find(idL, "platinum", 1, true) ~= nil
        then
            intrinsicPrice = intrinsicPrice * 1.85
        elseif string.find(idL, "gold", 1, true) ~= nil then
            intrinsicPrice = intrinsicPrice * 1.35
        elseif string.find(idL, "silver", 1, true) ~= nil then
            intrinsicPrice = intrinsicPrice * 0.72
        end
    end
    if hasTag(tags, "Trade.Novelty") then
        local wt = type(details) == "table" and tonumber(details.weight)
            or (type(details) == "table" and type(details.priceHeuristic) == "table"
                and tonumber(details.priceHeuristic.weight))
            or nil
        if wt ~= nil and wt > 0 and wt <= 0.05 then
            intrinsicPrice = math.max(0.15, intrinsicPrice * 0.12)
        end
    end
    if hasTag(tags, "Trade.Unsellable") then
        intrinsicPrice = math.min(5.0, intrinsicPrice)
    end
    local saturated = (ratio <= 2.5) and (basePrice >= ceilV * 0.97)

    local summary = {
        bandKey = bandKey,
        category = details and details.category or "Misc",
        min = floorV,
        max = ceilV,
        kVanilla = kVanilla,
        response = kVanilla,
        exponent = gamma,
        score = s,
        ratio = ratio,
        progress = progress,
        basePrice = basePrice,
        craftMultiplier = craftMult,
        craftTag = craftTag,
        rarityMultiplier = rarityMult,
        rarityTag = rarityTag,
        tradeMultiplier = tradeMult,
        saturated = saturated,
        overflow = ratio > 2.5,
    }

    return intrinsicPrice, summary
end

return Curves
