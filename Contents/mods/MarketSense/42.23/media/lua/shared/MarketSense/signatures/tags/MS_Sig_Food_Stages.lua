-- MarketSense Food signature classification stages (package, exact, named, recipe, token).
local A = require "MarketSense/signatures/tags/MS_Sig_Food_Admission"

local Stages = {}

local function isCannedOrJarred(ctx)
    local text = table.concat({
        ctx.idLower or "", ctx.displayNameLower or "", ctx.descriptionLower or "",
        ctx.iconLower or "", ctx.worldStaticModelLower or "", ctx.worldObjectSpriteLower or "",
        ctx.replaceOnUseLower or "", ctx.replaceOnCookedLower or "", ctx.onCookedLower or "",
        ctx.doubleClickRecipeLower or "", ctx.evolvedRecipeNameLower or "",
    }, " ")
    local replaceOnUse = ctx.replaceOnUseLower or ""

    if not A.hasPackagingEvidence(ctx) then return false end

    return A.containsAny(replaceOnUse, { "tincanempty", "emptyjar" })
        or A.containsAny(text, { "canned", "jar", "rationcan", "tincan", "canopen" })
        or (ctx.lootTypeLower or "") == "cannedfood"
        or A.contains(ctx.onCookedLower or "", "cannedfood")
end

function Stages.packageStage(ctx, admission)
    local doubleClickRecipe = ctx.doubleClickRecipeLower or ""
    local onCooked = ctx.onCookedLower or ""
    local replaceOnUse = ctx.replaceOnUseLower or ""

    if A.contains(doubleClickRecipe, "openboxofcannedfood") then
        return A.makeResult("FoodNonPerishableBoxed", 0.97, "package", "food_box_recipe", A.admissionDetails(admission))
    end
    if A.contains(doubleClickRecipe, "openboxofwine") or A.contains(doubleClickRecipe, "openpackofbeer") then
        return A.makeResult("BeverageBox", 0.96, "package", "beverage_box_recipe", A.admissionDetails(admission))
    end
    if A.contains(doubleClickRecipe, "opencannedfood") or A.contains(doubleClickRecipe, "openwaterrationcan") then
        return A.makeResult("FoodNonPerishableCanned", 0.97, "package", "food_can_open_recipe", A.admissionDetails(admission))
    end
    if isCannedOrJarred(ctx) then
        return A.makeResult("FoodNonPerishableCanned", 0.96, "package", "food_canned_or_jarred_fields", A.admissionDetails(admission))
    end
    if A.hasTagAlias(ctx, "preservedfood") and A.hasTagAlias(ctx, "hasmetal")
        and (A.contains(onCooked, "cannedfood") or A.contains(replaceOnUse, "tincanempty")) then
        return A.makeResult("FoodNonPerishableCanned", 0.95, "package", "food_preserved_metal", A.admissionDetails(admission))
    end
    return nil
end

function Stages.exactStage(ctx, prefix, admission)
    local eatType = ctx.eatTypeLower or ""
    local foodType = A.normalizeFoodType(ctx)

    if A.hasTagAlias(ctx, "herbaltea") then
        return A.makeResult("FoodTea", 0.92, "exact", "food_herbal_tea_tag", A.admissionDetails(admission))
    end
    if A.hasTagAlias(ctx, "canbedividedinbowls") or A.hasTagAlias(ctx, "canbedividediinbowls") or eatType == "pot" then
        return A.makeResult(prefix .. "Dish", 0.93, "exact", "food_dish", A.admissionDetails(admission))
    end
    if A.hasTagAlias(ctx, "fishmeat") then
        return A.makeResult(prefix .. "Seafood", 0.94, "exact", "food_seafood_tag", A.admissionDetails(admission))
    end
    if A.hasTagAlias(ctx, "cheese") then
        return A.makeResult(prefix .. "Cheese", 0.93, "exact", "food_cheese_tag", A.admissionDetails(admission))
    end
    if A.hasTagAlias(ctx, "meat") or A.hasTagAlias(ctx, "animalmeat") then
        return A.makeResult(prefix .. "Meat", 0.93, "exact", "food_meat_tag", A.admissionDetails(admission))
    end
    if A.hasTagAlias(ctx, "fruit") or A.hasTagAlias(ctx, "fruits") then
        return A.makeResult(prefix .. "Fruits", 0.92, "exact", "food_fruits_tag", A.admissionDetails(admission))
    end
    if A.hasTagAlias(ctx, "vegetable") or A.hasTagAlias(ctx, "vegetables") then
        return A.makeResult(prefix .. "Vegetables", 0.92, "exact", "food_vegetables_tag", A.admissionDetails(admission))
    end
    if A.hasTagAlias(ctx, "candy") or A.hasTagAlias(ctx, "sweets") then
        return A.makeResult(prefix .. "Candy", 0.91, "exact", "food_candy_tag", A.admissionDetails(admission))
    end
    if A.hasTagAlias(ctx, "baking") or A.hasTagAlias(ctx, "flour") then
        return A.makeResult(prefix .. "Baking", 0.91, "exact", "food_baking_tag", A.admissionDetails(admission))
    end
    if ctx.isSpice == true or A.hasTagAlias(ctx, "salt") or A.hasTagAlias(ctx, "spice") then
        return A.makeResult("FoodSpice", 0.91, "exact", "food_spice_fields", A.admissionDetails(admission))
    end
    if foodType then
        return A.makeFoodResult(prefix, foodType, 0.90, "exact", "food_type", admission, {
            foodType = foodType,
        })
    end
    return nil
end

function Stages.namedStage(ctx, admission)
    local itemId = ctx.idLower or ""
    local text = table.concat({
        ctx.idLower or "", ctx.displayNameLower or "", ctx.descriptionLower or "",
        ctx.iconLower or "", ctx.tooltipLower or "",
    }, " ")
    if A.containsAny(text, { "animalmilkpowder", "milkpowder" }) then
        return A.makeResult("FoodNonPerishableDairy", 0.88, "name", "food_name_dairy", A.admissionDetails(admission))
    end
    if A.contains(text, "bitters") then
        return A.makeResult("FoodNonPerishableBeverage", 0.84, "name", "food_name_bitter_beverage", A.admissionDetails(admission))
    end
    if A.containsAny(text, { "hops", "hopflower" }) then
        return A.makeResult("FoodHerb", 0.86, "name", "food_name_hops", A.admissionDetails(admission))
    end
    if A.containsAny(text, { "ryesheaf", "wheatsheaf" }) then
        return A.makeResult("FoodLivestock", 0.86, "name", "food_name_animal_feed", A.admissionDetails(admission))
    end
    if A.containsAny(text, { "leech", "tadpole", "ladybug" }) then
        return A.makeResult("FoodInsect", 0.86, "name", "food_name_fishing_bait", A.admissionDetails(admission))
    end
    if A.contains(itemId, "seedpaste") then
        return A.makeResult("FoodSeed", 0.84, "name", "food_name_seed_paste", A.admissionDetails(admission))
    end
    if itemId == "gum" or A.containsAny(itemId, { "gummy", "fries", "frozen_frenchfries", "frozen_tatodots", "popcorn" }) then
        return A.makeFoodResult(A.perishablePrefix(ctx), "Snack", 0.84, "name", "food_name_snack", admission)
    end
    if A.containsAny(itemId, { "coneicecream", "fudgeepop", "creamocle", "popsicle", "icecreamsandwich" }) then
        return A.makeFoodResult(A.perishablePrefix(ctx), "Candy", 0.84, "name", "food_name_frozen_treat", admission)
    end
    if A.containsAny(itemId, {
        "burritorecipe", "hotdogpack", "maki", "onigiri", "perogies", "springroll",
        "sushiegg", "tacorecipe",
    }) then
        return A.makeFoodResult(A.perishablePrefix(ctx), "Meal", 0.84, "name", "food_name_prepared_meal", admission)
    end
    if A.containsAny(itemId, { "jellyroll", "smore", "tacoshell", "tortilla", "waffles", "cone" }) then
        return A.makeFoodResult(A.perishablePrefix(ctx), "Baking", 0.84, "name", "food_name_baked_item", admission)
    end
    if A.contains(text, "gravymix") then
        return A.makeResult("FoodNonPerishableSauce", 0.87, "name", "food_name_sauce_mix", A.admissionDetails(admission))
    end
    if A.contains(text, "hopsdried") then
        return A.makeResult("FoodHerb", 0.86, "name", "food_name_dried_herb", A.admissionDetails(admission))
    end
    if A.contains(text, "pancakemix") then
        return A.makeResult("FoodNonPerishableBaking", 0.88, "name", "food_name_baking_mix", A.admissionDetails(admission))
    end
    local moduleName = string.lower(tostring(ctx.moduleName or ""))
    if moduleName ~= "" and moduleName ~= "base" and ctx.isCraftRecipeProduct == true then
        return A.makeResult("FoodModSpecific", 0.80, "name", "food_mod_recipe_product", A.admissionDetails(admission))
    end
    return nil
end

function Stages.recipeStage(ctx)
    local recipe = ctx.evolvedRecipeLower or ""
    local recipeName = ctx.evolvedRecipeNameLower or ""
    local sound = ctx.customEatSoundLower or ""
    local calories = tonumber(ctx.calories) or 0
    local proteins = tonumber(ctx.proteins) or 0
    local lipids = tonumber(ctx.lipids) or 0
    local thirst = tonumber(ctx.thirst) or 0

    if A.hasTagAlias(ctx, "fishmeat")
        or ((ctx.isFishingLure or A.contains(recipe, "addbaittochum"))
            and (ctx.isDangerousUncooked or A.contains(recipeName, "fish") or A.containsAny(ctx.idLower or "", { "fish", "roe" }))) then
        return "Seafood", "food_recipe_seafood"
    end
    if A.contains(recipe, "fruitsalad") or A.contains(recipe, "piesweet")
        or A.contains(sound, "eatingfruit")
        or A.containsAny(recipeName, { "fruit", "apple", "peach", "pineapple", "berry" }) then
        return "Fruits", "food_recipe_fruits"
    end
    if A.containsAny(recipe, { "stir fry", "stirfry", "salad", "soup", "stew" })
        and calories <= 180 and proteins <= 8 and lipids <= 8
        and (thirst > 0 or A.containsAny(recipeName, { "carrot", "tomato", "corn", "pea", "potato", "vegetable" })) then
        return "Vegetables", "food_recipe_vegetables"
    end
    if A.containsAny(recipeName, { "sardine", "fish", "roe" }) then
        return "Seafood", "food_recipe_seafood_name"
    end
    if A.containsAny(recipeName, { "beef", "meat", "pork", "chicken" })
        or (proteins >= 12 and calories >= 120 and not A.contains(recipe, "fruitsalad")) then
        return "Meat", "food_recipe_meat"
    end
    if A.containsAny(recipe, { "cake", "muffin", "pancakes", "oatmeal" }) and calories >= 200 then
        return "Baking", "food_recipe_baking"
    end
    return nil, nil
end

function Stages.tokenStage(ctx)
    local text = table.concat({
        ctx.idLower or "", ctx.displayNameLower or "", ctx.descriptionLower or "",
        ctx.iconLower or "", ctx.worldStaticModelLower or "", ctx.evolvedRecipeNameLower or "",
    }, " ")

    if A.containsAny(text, {
        "apple", "banana", "berry", "berries", "cherry", "fruit", "grape",
        "grapefruit", "lemon", "lime", "orange", "peach", "pear", "pineapple",
        "strawberr", "watermelon",
    }) then
        return "Fruits", "food_token_fruits"
    end
    if A.containsAny(text, {
        "beet", "broccoli", "cabbage", "carrot", "cucumber", "eggplant",
        "leek", "lettuce", "onion", "pea", "pepper", "potato", "radish",
        "tomato", "vegetable", "zucchini",
    }) then
        return "Vegetables", "food_token_vegetables"
    end
    if A.containsAny(text, {
        "catfish", "crappie", "fish", "aligatorgar", "alligatorgar", "lobster", "roe", "salmon",
        "sardine", "seafood", "shrimp", "trout",
    }) then
        return "Seafood", "food_token_seafood"
    end
    if A.containsAny(text, {
        "bacon", "beef", "chicken", "meat", "mutton", "pork", "poultry",
        "rabbit", "sausage", "steak", "venison",
    }) then
        return "Meat", "food_token_meat"
    end
    return nil, nil
end

return Stages
