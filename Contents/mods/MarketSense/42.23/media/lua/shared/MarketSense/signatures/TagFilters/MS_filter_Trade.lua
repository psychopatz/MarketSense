-- MS_filter_Trade.lua
-- Axis 3 (6 composable tags): Market Liquidity & Tradability.
-- Trade.Staple | Trade.Specialty | Trade.Luxury | Trade.Novelty | Trade.Perishable | Trade.Unsellable
-- Purely structural: shelf-life, utility, combat/technical specialization,
-- precious/luxury cues, cosmetic/decorative cues, and refuse/dummy quarantine.

require "MarketSense/MS_Core"
require "MarketSense/MS_TagEvidence"

MarketSense = MarketSense or {}
MarketSense.Filters = MarketSense.Filters or {}
MarketSense.Filters.Trade = MarketSense.Filters.Trade or {}

local Filter = MarketSense.Filters.Trade
local TagEvidence = MarketSense.TagEvidence

local UNSELLABLE_NEEDLES = {
    "garbage", "trash", "rubbish", "refuse", "dummy", "debug", "testitem",
    "placeholder", "emptywrapper", "tincanempty", "popcanempty", "brokenglass",
    "deadrat", "deadmouse", "rotten", "spoiled", "tainted", "soiled", "feces",
    "manure", "dung", "unusable", "ruined", "shattered", "destroyed",
}

local LUXURY_NEEDLES = {
    "platinum", "diamond", "emerald", "ruby", "sapphire",
    "amethyst", "gemstone", "jewelry", "jewellery", "necklace",
    "earring", "bracelet", "brooch", "locket", "tiara", "crown", "signet",
    "pocketwatch", "luxury", "antique", "finewine", "champagne",
    "bourbon", "whiskey", "brandy", "cognac", "caviar", "truffle",
}

local WORD_LUXURY_NEEDLES = {
    "gold", "silver", "cigar", "pearl", "scotch",
}

local function matchesWordToken(text, word)
    local s = string.find(text, word, 1, true)
    while s do
        local before = s > 1 and string.sub(text, s - 1, s - 1) or ""
        local after = string.sub(text, s + #word, s + #word)
        local beforeOk = before == "" or string.match(before, "[^a-z]") ~= nil
        local afterOk = after == "" or string.match(after, "[^a-z]") ~= nil
        if beforeOk and afterOk then
            return true
        end
        s = string.find(text, word, s + 1, true)
    end
    return false
end

local function matchesWordAny(ctx, words)
    if not ctx then return false end
    local tok = type(ctx.tokens) == "table" and ctx.tokens or nil
    if tok then
        for i = 1, #words do
            if tok[words[i]] == true then return true end
        end
        return false
    end
    local idL = tostring(ctx.idLower or "")
    local nameL = tostring(ctx.displayNameLower or "")
    for i = 1, #words do
        local w = words[i]
        if matchesWordToken(idL, w) or matchesWordToken(nameL, w) then
            return true
        end
    end
    return false
end

local NOVELTY_NEEDLES = {
    "spiffo", "plush", "teddy", "doll", "toy", "actionfigure", "yoyo",
    "rubberduck", "chess", "checkers", "playingcards", "dice", "boardgame",
    "videogame", "makeup", "lipstick", "eyeshadow", "mascara", "hairdye",
    "perfume", "cologne", "dogbowl", "petbowl", "cattoy", "dogtoy", "leash",
    "collar", "trophy", "poster", "painting", "wallpaper", "paint_", "trim",
    "ornament", "statue", "plaque", "memento", "novelty", "costume", "partyhat",
    "balloon", "confetti", "souvenir", "snowglobe", "bobblehead", "gnome",
    "flamingo", "pictureframe", "photo", "postcard", "polaroid", "doodle",
    "crayon", "chalk", "marbles", "rubik", "pinbadge", "keychain", "sticker",
    "capgun",
}

local CLOTHING_NOVELTY_NEEDLES = {
    "spiffo", "costume", "partyhat", "clown", "santa", "makeup", "lipstick",
    "eyeshadow", "mascara", "novelty", "mascot", "bunny", "tinfoilhat",
    "newspaperhat",
}

local SPECIALTY_MED_NEEDLES = {
    "antibiotic", "suture", "scalpel", "forceps", "tweezers", "firstaidkit",
    "traumakit", "defib", "morphine", "epinephrine", "insulin", "stethoscope",
    "splint", "tourniquet", "surgical", "syringe", "ivbag",
}

local STAPLE_TOOL_NEEDLES = {
    "hammer", "saw", "screwdriver", "wrench", "crowbar", "axe", "knife",
    "shovel", "trowel", "canopener", "scissors", "needle", "matches", "lighter",
    "flashlight", "torch", "rope", "twine", "ducttape", "woodglue", "glue",
    "nails", "screws", "bolts", "battery", "gascan", "jerrycan", "propane",
    "bandage", "disinfectant", "alcoholwipes", "painkillers", "vitamins",
    "sleepingtablets", "betablockers", "antidepressants", "cottonballs",
    "soap", "bleach", "waterbottle", "canteen",
}

local function hasTag(tags, target)
    for i = 1, #(tags or {}) do
        if tags[i] == target then return true end
    end
    return false
end

local function addUnique(tags, tag)
    if not hasTag(tags, tag) then
        tags[#tags + 1] = tag
    end
end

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

function Filter.apply(ctx, result)
    result = result or {}
    local tags = result.tags or {}
    local cat = tostring(result.category or "Misc")
    local prim = tostring(result.primary or "")
    local sub = tostring(result.subcategory or "")

    -- 1. Trade.Unsellable (garbage/waste, dummy/debug, broken/rotten/dung)
    local isUnsellable = (ctx and (
            ctx.isHidden == true
            or ctx.isObsolete == true
            or ctx.isDung == true
            or ctx.isRotten == true
            or ctx.isBurnt == true
        ))
        or hasTag(tags, "Hazard.Broken")
        or (cat == "Misc" and textMatchesAny(ctx, UNSELLABLE_NEEDLES))
        or (cat == "Food" and (ctx and (ctx.isRotten == true or ctx.isBurnt == true)))
        or (string.find(tostring(ctx and ctx.idLower or ""), "debug", 1, true) ~= nil)
        or (string.find(tostring(ctx and ctx.idLower or ""), "dummy", 1, true) ~= nil)

    if isUnsellable then
        addUnique(tags, "Trade.Unsellable")
        result.tags = tags
        return result
    end

    -- 2. Trade.Perishable (short shelf life <= 5 days fresh)
    local daysFresh = tonumber(ctx and (ctx.foodDaysFresh or ctx.daysFresh)) or 0
    local isPerishable = (cat == "Food" or cat == "Beverage" or cat == "Liquid")
        and daysFresh > 0 and daysFresh <= 5
    if isPerishable then
        addUnique(tags, "Trade.Perishable")
    end

    -- 3. Trade.Luxury (jewelry, fine watches, precious metals, rare antiques/fine spirits)
    local idLower = tostring(ctx and ctx.idLower or "")
    local isDecorSurface = (cat == "Building") and (
        string.find(idLower, "wallpaper", 1, true) ~= nil
        or string.find(idLower, "paint", 1, true) ~= nil
        or string.find(idLower, "curtain", 1, true) ~= nil
    )
    local isNonJewelryGarment = (cat == "Clothing")
        and string.find(prim, "Jewelry", 1, true) == nil
        and not TagEvidence.has(ctx, "jewelry")
        and string.find(idLower, "ring_", 1, true) == nil
        and string.find(idLower, "necklace", 1, true) == nil
        and string.find(idLower, "earring", 1, true) == nil
        and string.find(idLower, "bracelet", 1, true) == nil
        and string.find(idLower, "watch", 1, true) == nil
        and string.find(idLower, "glasses_", 1, true) == nil
        and string.find(idLower, "crown", 1, true) == nil
        and string.find(idLower, "tiara", 1, true) == nil
        and string.find(idLower, "locket", 1, true) == nil
    local isTape = string.find(idLower, "tape", 1, true) ~= nil
    local isLuxury = (not isDecorSurface and not isNonJewelryGarment and not isTape) and (
        textMatchesAny(ctx, LUXURY_NEEDLES)
        or (cat ~= "Food" and cat ~= "Medical" and matchesWordAny(ctx, WORD_LUXURY_NEEDLES))
        or string.find(prim, "Jewelry", 1, true) ~= nil
        or TagEvidence.has(ctx, "jewelry")
    )
    if isLuxury then
        addUnique(tags, "Trade.Luxury")
    end

    -- 4. Trade.Novelty (cosmetics, toys, plushies, pet items, purely decorative props/paint/wallpaper)
    local isEmptySeedPacket = (cat == "Literature")
        and string.find(idLower, "seed", 1, true) ~= nil
        and string.find(idLower, "empty", 1, true) ~= nil
    local isFunctionalSurvivalGear = (cat == "Building" and sub == "Survival")
        or string.find(idLower, "sleepingbag", 1, true) ~= nil
        or string.find(idLower, "tent", 1, true) ~= nil
    local matchesNoveltyText = (not isFunctionalSurvivalGear) and (
        (cat == "Clothing")
        and textMatchesAny(ctx, CLOTHING_NOVELTY_NEEDLES)
        or (cat ~= "Clothing" and textMatchesAny(ctx, NOVELTY_NEEDLES))
    )
    local isPreWarPaperMoney = (cat == "Misc")
        and (idLower == "money" or idLower == "moneybundle"
            or (type(ctx and ctx.tokens) == "table" and ctx.tokens["money"] == true))
    local isNovelty = matchesNoveltyText
        or isPreWarPaperMoney
        or isEmptySeedPacket
        or prim == "Memento"
        or prim == "LiteratureOrJunk"
        or prim == "LiteratureFlier"
        or prim == "LiteraturePhoto"
        or string.find(prim, "Decoration", 1, true) ~= nil
        or string.find(prim, "Cosmetic", 1, true) ~= nil
        or string.find(prim, "Toy", 1, true) ~= nil
    if isNovelty and not isLuxury then
        addUnique(tags, "Trade.Novelty")
    end

    -- 5. Trade.Specialty (firearms, weapon parts, military gear, trauma/surgical meds,
    --    power tools, generators, armor, electronics, skill books/schematics, large packs)
    local isFirearm = string.find(prim, "Firearm", 1, true) ~= nil
        or prim == "WeaponPart"
        or hasTag(tags, "FireMode.Single")
        or hasTag(tags, "FireMode.Manual")
        or hasTag(tags, "FireMode.SemiAuto")
        or hasTag(tags, "FireMode.Auto")
    local isSkillBook = (cat == "Literature") and (
        tostring(ctx and ctx.skillTrained or "") ~= ""
        or (type(ctx and ctx.learnedRecipes) == "table" and #(ctx.learnedRecipes) > 0)
        or string.find(prim, "SkillBook", 1, true) ~= nil
        or string.find(prim, "Recipe", 1, true) ~= nil
        or string.find(prim, "Schematic", 1, true) ~= nil
    )
    local isLargePack = (cat == "Container") and ((tonumber(ctx and ctx.capacity) or 0) >= 20)
    local isSpecialty = isFirearm
        or hasTag(tags, "Craft.Military")
        or hasTag(tags, "Protection.Armored")
        or (cat == "Electronics")
        or isSkillBook
        or isLargePack
        or (cat == "Medical" and textMatchesAny(ctx, SPECIALTY_MED_NEEDLES))
        or (cat == "Building" and (
            string.find(tostring(ctx and ctx.idLower or ""), "generator", 1, true) ~= nil
            or string.find(tostring(ctx and ctx.idLower or ""), "stove", 1, true) ~= nil
            or string.find(tostring(ctx and ctx.idLower or ""), "anvil", 1, true) ~= nil
            or string.find(tostring(ctx and ctx.idLower or ""), "welder", 1, true) ~= nil
            or string.find(tostring(ctx and ctx.idLower or ""), "mixer", 1, true) ~= nil
        ))
        or (cat == "Tool" and (
            string.find(tostring(ctx and ctx.idLower or ""), "blowtorch", 1, true) ~= nil
            or string.find(tostring(ctx and ctx.idLower or ""), "welding", 1, true) ~= nil
            or string.find(tostring(ctx and ctx.idLower or ""), "sledge", 1, true) ~= nil
            or string.find(tostring(ctx and ctx.idLower or ""), "chainsaw", 1, true) ~= nil
            or string.find(tostring(ctx and ctx.idLower or ""), "jack", 1, true) ~= nil
        ))
    if isSpecialty and not isNovelty then
        addUnique(tags, "Trade.Specialty")
    end

    -- 6. Trade.Staple (high-demand survival essentials)
    local isAmmo = string.find(prim, "Ammo", 1, true) ~= nil
    local isStaple = (not isNovelty and not isLuxury) and (
        (cat == "Food" and not isPerishable)
        or (cat == "Food" and isPerishable and (tonumber(ctx and ctx.calories) or 0) >= 80)
        or (cat == "Liquid" and (prim == "LiquidWater" or prim == "LiquidFuel" or prim == "LiquidGasoline"))
        or (cat == "Beverage" and not isLuxury)
        or (cat == "Medical" and not isSpecialty)
        or isAmmo
        or (cat == "Resource" and (
            sub == "Fuel" or sub == "Hardware" or sub == "Material"
            or textMatchesAny(ctx, STAPLE_TOOL_NEEDLES)
        ))
        or (cat == "Tool" and not isSpecialty)
        or (cat == "Clothing" and (hasTag(tags, "Theme.Winter") or hasTag(tags, "Theme.Rain")))
        or textMatchesAny(ctx, STAPLE_TOOL_NEEDLES)
    )
    if isStaple then
        addUnique(tags, "Trade.Staple")
    end

    result.tags = tags
    return result
end

return Filter
