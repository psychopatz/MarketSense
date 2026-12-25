-- MarketSense Food signature admission rules, food-type map, and result helpers.
require "MarketSense/signatures/tags/MS_TagMapper"
require "MarketSense/MS_TagEvidence"

local TagMapper = MarketSense.TagMapper
local TagEvidence = MarketSense.TagEvidence
local A = {}

local FOOD_TYPE_MAP = {
    animalfeed = "Livestock",
    bacon = "Meat",
    bakingfat = "Baking",
    bean = "Staple",
    beans = "Staple",
    beef = "Meat",
    berries = "Fruits",
    berry = "Fruits",
    bread = "Bread",
    candy = "Candy",
    catfood = "PetFood",
    cheese = "Cheese",
    chocolate = "Candy",
    citrus = "Fruits",
    cocoa = "NoExplicit",
    coffee = "Coffee",
    dairy = "Cheese",
    dogfood = "PetFood",
    dressing = "NoExplicit",
    egg = "Egg",
    fish = "Seafood",
    fruit = "Fruits",
    fruits = "Fruits",
    game = "Meat",
    garnish = "NoExplicit",
    greens = "Vegetables",
    herb = "Herb",
    herbal = "Herb",
    hotpepper = "HotPepper",
    insect = "Insect",
    lobster = "Seafood",
    meat = "Meat",
    meats = "Meat",
    mushroom = "Mushroom",
    noexplicit = "NoExplicit",
    nut = "Nut",
    oil = "Baking",
    pasta = "Staple",
    pepper = "HotPepper",
    pork = "Meat",
    poultry = "Meat",
    poulty = "Meat",
    preserved = "Preserved",
    rice = "Staple",
    roe = "Seafood",
    salt = "Spice",
    sauce = "NoExplicit",
    sausage = "Meat",
    seafood = "Seafood",
    seed = "Seed",
    snack = "Snack",
    soup = "Portion",
    spice = "Spice",
    spread = "NoExplicit",
    stock = "Stock",
    sugar = "Sugar",
    tea = "Tea",
    thickener = "Baking",
    vegetable = "Vegetables",
    vegetables = "Vegetables",
    venison = "Meat",

    beer = "Skip",
    champagne = "Skip",
    juice = "Skip",
    liquor = "Skip",
    milk = "Skip",
    softdrink = "Skip",
    wine = "Skip",
}

local PERISHABLE_VARIANTS = {
    Baking = true, Bread = true, Candy = true, Cheese = true, Dairy = true,
    Dish = true, Fruits = true, Meal = true, Meat = true, Portion = true,
    Seafood = true, Snack = true, Vegetables = true,
}

local NONPERISHABLE_VARIANTS = {
    Baking = true, Bread = true, Candy = true, Canned = true, Cheese = true,
    Dairy = true, Dish = true, Fruits = true, Meat = true, Portion = true,
    Seafood = true, Snack = true, Vegetables = true,
}

local function push(list, value)
    if value == nil or value == "" then return end
    list[#list + 1] = tostring(value)
end

local function cloneList(list)
    local result = {}
    for _, value in ipairs(list or {}) do
        result[#result + 1] = value
    end
    return result
end

local function hasTag(ctx, token)
    return TagEvidence.has(ctx, token)
end

function A.hasTagAlias(ctx, token)
    return hasTag(ctx, token) or hasTag(ctx, "base" .. token)
end

local function itemTypeIs(ctx, ...)
    local itemType = ctx.itemTypeToken or ""
    for _, token in ipairs({...}) do
        if itemType == token then return true end
    end
    return false
end

function A.contains(text, token)
    return string.find(tostring(text or ""), token, 1, true) ~= nil
end

function A.containsAny(text, tokens)
    for _, token in ipairs(tokens or {}) do
        if A.contains(text, token) then return true end
    end
    return false
end

local function detail(stage, source, extra)
    local details = { stage = stage, source = source }
    for key, value in pairs(extra or {}) do
        details[key] = value
    end
    return details
end

function A.makeResult(token, confidence, stage, source, extra)
    return TagMapper.makeResult(token, confidence, detail(stage, source, extra))
end

function A.normalizeFoodType(ctx)
    local token = ctx.foodTypeToken or ""
    if token == "" then return nil end
    if string.sub(token, 1, 8) == "foodtype" then
        token = string.sub(token, 9)
    end
    return FOOD_TYPE_MAP[token] or token
end

local function hasAnyFoodTag(ctx)
    return A.hasTagAlias(ctx, "preservedfood")
        or A.hasTagAlias(ctx, "fishmeat")
        or A.hasTagAlias(ctx, "cheese")
        or A.hasTagAlias(ctx, "meat")
        or A.hasTagAlias(ctx, "animalmeat")
        or A.hasTagAlias(ctx, "fruit")
        or A.hasTagAlias(ctx, "fruits")
        or A.hasTagAlias(ctx, "vegetable")
        or A.hasTagAlias(ctx, "vegetables")
        or A.hasTagAlias(ctx, "candy")
        or A.hasTagAlias(ctx, "sweets")
        or A.hasTagAlias(ctx, "baking")
        or A.hasTagAlias(ctx, "flour")
        or A.hasTagAlias(ctx, "salt")
        or A.hasTagAlias(ctx, "spice")
        or A.hasTagAlias(ctx, "minoringredient")
end

function A.hasPackagingEvidence(ctx)
    local text = table.concat({
        ctx.idLower or "", ctx.displayNameLower or "", ctx.descriptionLower or "",
        ctx.iconLower or "", ctx.worldStaticModelLower or "", ctx.worldObjectSpriteLower or "",
        ctx.replaceOnUseLower or "", ctx.replaceOnCookedLower or "", ctx.onCookedLower or "",
        ctx.doubleClickRecipeLower or "",
    }, " ")

    return ctx.isCannedFood == true
        or ctx.isPackaged == true
        or A.hasTagAlias(ctx, "preservedfood")
        or A.hasTagAlias(ctx, "hasmetal")
        or (ctx.lootTypeLower or "") == "cannedfood"
        or A.contains(ctx.onCookedLower or "", "cannedfood")
        or A.containsAny(ctx.replaceOnUseLower or "", { "tincanempty", "emptyjar" })
        or A.containsAny(ctx.doubleClickRecipeLower or "", {
            "openboxofcannedfood", "opencannedfood", "openwaterrationcan",
        })
        or A.containsAny(text, { "canned", "jar", "rationcan", "tincan", "canopen" })
end

local function hasIdentityEvidence(ctx)
    return ctx.isFoodInstance == true
        or itemTypeIs(ctx, "food", "eat", "eatsmall")
        or (ctx.displayCategoryToken or "") == "food"
        or (ctx.lootTypeLower or "") == "food"
        or (ctx.lootTypeLower or "") == "cannedfood"
        or (ctx.foodTypeToken or "") ~= ""
end

local function hasNutritionEvidence(ctx) return ctx.hasFoodNutritionEvidence == true end
local function hasSpoilageEvidence(ctx) return ctx.hasFoodSpoilageEvidence == true end
local function hasRecipeEvidence(ctx) return ctx.hasFoodRecipeEvidence == true end

local function hasNamedFoodEvidence(ctx)
    local text = table.concat({
        ctx.idLower or "", ctx.displayNameLower or "", ctx.descriptionLower or "",
        ctx.iconLower or "", ctx.tooltipLower or "",
    }, " ")
    if A.containsAny(text, {
        "animalmilkpowder", "bitters", "gravymix", "hopsdried", "pancakemix",
    }) then
        return true
    end
    local moduleName = string.lower(tostring(ctx.moduleName or ""))
    return moduleName ~= "" and moduleName ~= "base"
        and ctx.isCraftRecipeProduct == true
        and (ctx.displayCategoryToken or "") == "food"
end

function A.buildAdmission(ctx)
    local vetoHits = {}
    local signalHits = {}

    if ctx.isFluidContainer == true then push(vetoHits, "fluid_container") end
    if A.hasTagAlias(ctx, "iscompostable") then push(vetoHits, "compostable") end
    if ctx.isDung == true then push(vetoHits, "is_dung") end
    if A.hasTagAlias(ctx, "animalhead") then push(vetoHits, "animal_head") end
    if A.hasTagAlias(ctx, "animalbrain") then push(vetoHits, "animal_brain") end
    if A.hasTagAlias(ctx, "feather") then push(vetoHits, "feather") end
    if A.hasTagAlias(ctx, "smokable") then push(vetoHits, "smokable") end
    if (ctx.displayCategoryToken or "") == "junk" then push(vetoHits, "display_junk") end
    if (ctx.displayCategoryToken or "") == "explosives" or (ctx.lootTypeLower or "") == "weapon" then
        push(vetoHits, "weapon_like")
    end
    if ctx.isDrainable == true and not ctx.isFoodInstance
        and not A.hasPackagingEvidence(ctx) and not hasNamedFoodEvidence(ctx) then
        push(vetoHits, "drainable_non_food")
    end
    if (ctx.displayCategoryToken or "") == "medical" or (ctx.displayCategoryToken or "") == "firstaid"
        or (ctx.lootTypeLower or "") == "medical" then
        push(vetoHits, "medical_like")
    end
    if (ctx.displayCategoryToken or "") == "drugs"
        and ctx.isCantEat == true
        and not hasNutritionEvidence(ctx)
        and not hasRecipeEvidence(ctx) then
        push(vetoHits, "drug_non_edible")
    end
    -- Gardening harvests/tools sometimes inherit base:food for spoilage or recipes.
    if (ctx.displayCategoryToken or "") == "gardening" and ctx.isCantEat == true then
        push(vetoHits, "non_food_gardening")
    end
    if (ctx.displayCategoryToken or "") == "tool"
        and ctx.isCantEat == true
        and not hasNutritionEvidence(ctx)
        and not hasRecipeEvidence(ctx) then
        push(vetoHits, "non_food_tool")
    end
    if A.hasTagAlias(ctx, "farmingloot") and ctx.isCantEat == true
        and A.containsAny(ctx.idLower or "", { "grasstuft", "haytuft" }) then
        push(vetoHits, "non_food_animal_feed")
    end
    if (ctx.displayCategoryToken or "") == "corpse" or A.hasTagAlias(ctx, "animalcorpse") then
        push(vetoHits, "animal_corpse")
    end

    if ctx.isFoodInstance == true then push(signalHits, "food_instance") end
    if itemTypeIs(ctx, "food", "eat", "eatsmall") then push(signalHits, "food_item_type") end
    if (ctx.displayCategoryToken or "") == "food" then push(signalHits, "display_food") end
    if (ctx.foodTypeToken or "") ~= "" then push(signalHits, "food_type") end
    if hasNutritionEvidence(ctx) then push(signalHits, "nutrition") end
    if hasSpoilageEvidence(ctx) then push(signalHits, "finite_spoilage") end
    if hasRecipeEvidence(ctx) then push(signalHits, "recipe") end
    if A.hasPackagingEvidence(ctx) then push(signalHits, "packaging") end
    if hasAnyFoodTag(ctx) then push(signalHits, "food_tag") end
    if hasNamedFoodEvidence(ctx) then push(signalHits, "named_food") end

    local accepted = false
    if #vetoHits == 0 then
        local hasContentEvidence = hasNutritionEvidence(ctx)
            or hasSpoilageEvidence(ctx)
            or hasRecipeEvidence(ctx)
            or A.hasPackagingEvidence(ctx)
            or hasAnyFoodTag(ctx)
            or hasNamedFoodEvidence(ctx)
            or (ctx.foodTypeToken or "") ~= ""
            or (ctx.eatTypeLower or "") ~= ""

        if A.hasPackagingEvidence(ctx)
            and ((ctx.displayCategoryToken or "") == "food"
                or (ctx.lootTypeLower or "") == "cannedfood"
                or ctx.isFoodInstance == true
                or hasNutritionEvidence(ctx)
                or hasAnyFoodTag(ctx)) then
            accepted = true
        elseif hasIdentityEvidence(ctx) and hasContentEvidence then
            accepted = true
        elseif ctx.isFoodInstance == true and hasContentEvidence then
            accepted = true
        end
    end

    return {
        accepted = accepted,
        reason = accepted and "admitted" or (#vetoHits > 0 and "vetoed" or "no_food_evidence"),
        vetoHits = vetoHits,
        signalHits = signalHits,
    }
end

function A.admissionDetails(admission)
    return {
        admissionAccepted = admission.accepted == true,
        admissionReason = admission.reason or "",
        admissionVetoHits = cloneList(admission.vetoHits),
        admissionSignalHits = cloneList(admission.signalHits),
    }
end

function A.perishablePrefix(ctx)
    local perishable = ctx.canAge == true
        or (tonumber(ctx.foodDaysFresh) or 0) > 0
        or (tonumber(ctx.foodDaysRotten) or 0) > 0
    return perishable and "FoodPerishable" or "FoodNonPerishable"
end

function A.makeFoodResult(prefix, suffix, confidence, stage, source, admission, extra)
    if suffix == nil or suffix == "" then return nil end

    local details = A.admissionDetails(admission)
    for key, value in pairs(extra or {}) do
        details[key] = value
    end

    if suffix == "Skip" then return { matched = false, confidence = 0 } end
    if suffix == "Canned" then
        return A.makeResult("FoodNonPerishableCanned", confidence, stage, source, details)
    end
    if suffix == "Preserved" then
        return A.makeResult("FoodPreserved", confidence, stage, source, details)
    end
    if prefix == "FoodPerishable" and PERISHABLE_VARIANTS[suffix] then
        return A.makeResult(prefix .. suffix, confidence, stage, source, details)
    end
    if prefix == "FoodNonPerishable" and NONPERISHABLE_VARIANTS[suffix] then
        return A.makeResult(prefix .. suffix, confidence, stage, source, details)
    end
    return A.makeResult("Food" .. suffix, confidence, stage, source, details)
end

return A
