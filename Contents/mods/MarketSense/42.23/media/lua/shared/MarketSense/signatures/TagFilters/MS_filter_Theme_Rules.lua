-- Lean 12-tag Theme rules (Axis 6): ONLY active game mechanics.
-- Events/Domains: Theme.Combat, Theme.Medical, Theme.Survival, Theme.Power,
--                 Theme.Fuel, Theme.Communication, Theme.Toolcraft, Theme.Sanitation
-- Weather:        Theme.Winter, Theme.Rain
-- Quirks:         Theme.Smoking, Theme.Alcohol
-- All retired fabric/macro/season/activity/appearance themes have been deleted.

local Rules = {}

Rules.ALLOWED_THEMES = {
    ["Theme.Combat"] = true,
    ["Theme.Medical"] = true,
    ["Theme.Survival"] = true,
    ["Theme.Power"] = true,
    ["Theme.Fuel"] = true,
    ["Theme.Communication"] = true,
    ["Theme.Toolcraft"] = true,
    ["Theme.Sanitation"] = true,
    ["Theme.Winter"] = true,
    ["Theme.Rain"] = true,
    ["Theme.Smoking"] = true,
    ["Theme.Alcohol"] = true,
}

Rules.TEXT_FIELDS = {
    { name = "fullType", key = "fullLower" },
    { name = "itemId", key = "idLower" },
    { name = "displayName", key = "displayNameLower" },
    { name = "displayCategory", key = "displayCategoryLower" },
    { name = "itemType", key = "itemTypeLower" },
    { name = "description", key = "descriptionLower" },
}

Rules.TEXT_RULES = {
    {
        tag = "Theme.Combat",
        terms = {
            "tactical", "military", "army", "swat", "combat", "holster", "ammo",
            "bullet", "magazine", "firearm", "rifle", "shotgun", "pistol", "revolver",
            "grenade", "kevlar", "bulletproof", "ballistic", "riot", "bayonet",
            "suppressor", "silencer", "riflescope", "x2scope", "x4scope", "x8scope",
            "holosight", "reddot", "katana", "machete",
        },
    },
    {
        tag = "Theme.Medical",
        terms = {
            "bandage", "firstaid", "medical", "surgical", "suture", "antibiotic",
            "disinfectant", "painkiller", "splint", "tourniquet", "syringe",
            "sterile", "antiseptic", "gauze", "tweezers", "scalpel", "stethoscope",
            "vitamins", "betablocker", "antidepressant", "sleepingtablet", "trauma",
        },
    },
    {
        tag = "Theme.Survival",
        terms = {
            "camping", "tent", "sleepingbag", "canteen", "compass", "waterpurif",
            "campfire", "kindling", "flint", "tarp", "poncho", "backpack", "rucksack",
            "mre", "fieldration", "combatration", "wiresnare", "snaretrap", "fishingrod",
            "fishingline", "fishhook", "forage", "survival", "bushcraft", "paracord", "flare",
        },
    },
    {
        tag = "Theme.Power",
        terms = {
            "generator", "battery", "carbattery", "solarpanel", "inverter", "transformer",
            "powerbank", "amplifier", "electric", "wire", "cable", "lightbulb", "bulb",
            "circuit", "fuse", "relay", "electronics", "flashlight", "floodlight",
        },
    },
    {
        tag = "Theme.Fuel",
        terms = {
            "gascan", "jerrycan", "petrol", "gasoline", "diesel", "kerosene",
            "propane", "charcoal", "firewood", "coal", "fuel", "lighterfluid",
            "oilcan", "motoroil", "naphtha",
        },
    },
    {
        tag = "Theme.Communication",
        terms = {
            "walkietalkie", "walkie", "radio", "hamradio", "transceiver", "cb_radio",
            "cbradio", "intercom", "pager", "megaphone", "bullhorn", "receiver",
            "transmitter", "antenna", "headset", "earpiece",
        },
    },
    {
        tag = "Theme.Toolcraft",
        terms = {
            "hammer", "saw", "screwdriver", "wrench", "crowbar", "blowtorch", "welding",
            "welder", "anvil", "sledgehammer", "pliers", "tongs", "chisel", "drill",
            "nails", "screws", "bolts", "woodglue", "ducttape", "toolbox", "workbench",
            "carpentry", "metalworking", "mechanics", "smithing", "blacksmith", "jack",
            "lugwrench", "pipewrench", "boltcutters", "caliper", "level", "tapemeasure",
        },
    },
    {
        tag = "Theme.Sanitation",
        terms = {
            "soap", "bleach", "detergent", "shampoo", "toothpaste", "toothbrush",
            "toiletpaper", "tissue", "sponge", "mop", "broom", "cleaningliquid",
            "sanitizer", "disinfect", "bath", "towel", "washcloth", "deodorant",
            "laundry", "washingmachine",
        },
    },
    {
        tag = "Theme.Smoking",
        terms = {
            "cigarette", "cigar", "tobacco", "smokingpipe", "rollingpaper", "ashtray",
            "nicotine", "chewingtobacco", "snuff", "vape", "lighter", "matches",
        },
    },
    {
        tag = "Theme.Alcohol",
        terms = {
            "whiskey", "bourbon", "vodka", "gin", "rum", "tequila", "brandy", "cognac",
            "scotch", "wine", "champagne", "beer", "ale", "lager", "cider", "mead",
            "liquor", "spirits", "moonshine", "absinthe", "sake", "soju", "alcohol",
        },
    },
}

Rules.WINTER_TERMS = {
    "winter", "parka", "paddedjacket", "paddedpants", "snow", "thermal",
    "scarf", "beanie", "balaclava", "earmuffs", "gloves_leather", "mittens",
    "longjohns", "wool", "fleece", "furcoat", "trenchcoat", "overcoat",
}

Rules.RAIN_TERMS = {
    "poncho", "raincoat", "rainboots", "umbrella", "waterproof", "waders",
    "galoshes", "slicker", "oilskin", "raingear", "goretex",
}

return Rules
