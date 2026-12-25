-- Term, token, and field definitions for MarketSense Theme descriptor filter.
return {
    TEXT_FIELDS = {
        { name = "fullType", key = "fullLower" },
        { name = "itemId", key = "idLower" },
        { name = "displayName", key = "displayNameLower" },
        { name = "description", key = "descriptionLower" },
        { name = "displayCategory", key = "displayCategoryLower" },
        { name = "itemType", key = "itemTypeLower" },
        { name = "bodyLocation", key = "bodyLocationLower" },
        { name = "worldStaticModel", key = "worldStaticModelLower" },
        { name = "worldObjectSprite", key = "worldObjectSpriteLower" },
    },
    MATERIAL_FIELDS = {
        { name = "fullType", key = "fullLower" },
        { name = "itemId", key = "idLower" },
        { name = "displayName", key = "displayNameLower" },
        { name = "itemType", key = "itemTypeLower" },
        { name = "worldStaticModel", key = "worldStaticModelLower" },
        { name = "worldObjectSprite", key = "worldObjectSpriteLower" },
    },
    TEXT_RULES = {
        { tag = "Theme.Combat", terms = { "tactical", "military", "combat", "assault", "swat", "riot" } },
        { tag = "Theme.Police", terms = { "police", "officer", "sheriff", "deputy" } },
        { tag = "Theme.Militia", terms = { "militia", "hunter", "ranger" } },
        { tag = "Theme.Survival", terms = { "survival", "backpack", "camping", "hiking", "wilderness" } },
        { tag = "Theme.Winter", terms = { "winter", "snow", "cold", "insulated", "thermal" } },
        { tag = "Theme.Industrial", terms = { "industrial", "construction", "worker", "hardhat", "workwear" } },
        { tag = "Theme.Primitive", terms = { "primitive", "stone", "flint", "crude", "improvised" } },
        { tag = "Theme.Camouflage", terms = { "camo", "camouflage" } },
    },
    SUMMER_TERMS = {
        "summer", "tank top", "tanktop", "t-shirt", "t shirt", "tshirt",
        "shorts", "short sleeve", "short-sleeve", "sundress", "swimsuit",
        "swim suit", "bikini", "sandals", "flip flops", "flip-flops",
        "straw hat",
    },
    RAIN_TERMS = {
        "raincoat", "rain coat", "rain poncho", "poncho", "umbrella",
        "waterproof", "water proof", "gore-tex", "goretex", "rain boots",
        "rubber boots",
    },
    SWIMWEAR_TERMS = {
        "swimsuit", "swim suit", "swimming", "swim trunks", "swim fins",
        "bikini", "goggles", "diving", "dive mask", "diving mask", "snorkel",
        "wetsuit", "wet suit", "flippers", "swimwear",
    },
    SWIMWEAR_TOKENS = {
        "Swimwear", "Swimming", "Diving", "Swimsuit", "Wetsuit",
    },
    GROWING_TERMS = {
        "seed", "seed packet", "seed bag", "fertilizer", "fertiliser", "compost",
        "garden", "gardening", "garden tool", "planter", "watering can", "wateringcan",
        "pest control", "insecticide", "molluscide", "farming supply",
    },
    HUNTING_TERMS = {
        "hunting", "hunter", "hunting rifle", "hunting shotgun", "hunting bow",
        "deer hunting", "duck hunting", "birdshot", "buckshot", "varmint",
        "game load", "animal trap", "trap cage", "trapcrate", "trapsnare",
    },
    FISHING_TERMS = {
        "fishing rod", "fishingrod", "fishing hook", "fishinghook",
        "fishing line", "fishingline", "fishing net", "fishingnet",
        "fishing lure", "fishinglure", "jig lure", "jiglure", "minnow lure",
        "minnowlure", "fish bait", "fishbait", "bobber", "chum",
    },
    HOLIDAY_TERMS = {
        "holiday", "christmas", "xmas", "halloween", "thanksgiving", "easter",
        "valentine", "valentines", "new year", "newyear", "ornament", "stocking",
        "jack-o-lantern", "jackolantern",
    },
    HOLIDAY_TOKENS = {
        "Holiday", "Christmas", "Xmas", "Halloween", "Thanksgiving", "Easter",
        "Valentine", "Valentines", "NewYear", "Ornament", "Stocking",
        "JackOLantern",
    },
    GROWING_TOKENS = {
        "Gardening", "GardeningSeed", "GardeningSeedPacket", "GardeningCompostable",
        "GardeningCompost", "GardeningFertilizer", "GardeningPestControl",
        "GardeningHarvest", "ToolFarming", "ToolGardening", "ContainerSeedBag",
        "BuildingGarden", "BuildingGardenPlanter", "BuildingAgriculture",
        "BuildingAgricultureHay", "BuildingAgricultureLivestock",
        "BuildingAgricultureScarecrow",
    },
    HUNTING_TOKENS = {
        "MiscTrapping", "BuildingSurvivalTrap", "Trapping", "Hunting", "HuntingClothing",
        "HuntingWeapon", "HuntingAmmo",
    },
    FISHING_TOKENS = {
        "MiscFishing", "ToolFishing", "Fishing", "FishingRod", "FishingLure",
        "FishingBait", "FishingHook", "FishingLine", "FishingNet",
    },
    -- `ham` is omitted because it also occurs in food names.
    COMMUNICATION_TERMS = {
        "walkie-talkie", "walkie talkie", "walkietalkie", "walkie",
        "two-way radio", "two way radio", "twowayradio", "ham radio", "hamradio",
    },
    MATERIAL_RULES = {
        { tag = "Theme.Leather", terms = { "leather", "buckskin", "suede", "rawhide" } },
        { tag = "Theme.Denim", terms = { "denim", "jean", "jeans" } },
        { tag = "Theme.Wool", terms = { "wool", "woolen", "cashmere" } },
        { tag = "Theme.Silk", terms = { "silk" } },
        { tag = "Theme.Cotton", terms = { "cotton" } },
        { tag = "Theme.Rubber", terms = { "rubber", "latex" } },
        { tag = "Theme.Canvas", terms = { "canvas", "tarpaulin" } },
        { tag = "Theme.Fur", terms = { "fur" } },
    },
}
