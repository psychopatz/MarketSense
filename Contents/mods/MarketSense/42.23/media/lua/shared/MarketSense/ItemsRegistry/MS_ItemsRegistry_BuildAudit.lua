-- MarketSense ItemsRegistry build-time generic-food audit serialization.
local Shared = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_Shared"

local Audit = {}
local Registry = Shared.Registry

local GENERIC_FOOD_TAGS = {
    Food = true,
    FoodPerishable = true,
    FoodNonPerishable = true,
}

local function jsonBool(value)
    return value and "true" or "false"
end

local function jsonNumber(value)
    return tostring(tonumber(value) or 0)
end

local function jsonArray(values)
    local parts = {}
    for _, value in ipairs(values or {}) do
        parts[#parts + 1] = Shared.jsonString(value)
    end
    return "[" .. table.concat(parts, ", ") .. "]"
end

local function jsonField(lines, name, value, suffix)
    lines[#lines + 1] = "      " .. Shared.jsonString(name) .. ": " .. value .. (suffix or ",")
end

function Audit.collectFoodAuditEntry(ctx, tagInfo, primary, fileEntry)
    if not GENERIC_FOOD_TAGS[tostring(primary or "")] then
        return nil
    end

    local details = tagInfo and tagInfo.details or {}
    return {
        fullType = ctx.fullType,
        primary = primary,
        path = fileEntry and fileEntry.path or "",
        stage = details.stage or "",
        source = details.source or "",
        reason = details.reason or "",
        displayCategory = ctx.displayCategory,
        itemType = ctx.itemType,
        description = ctx.description,
        foodType = ctx.foodType,
        lootType = ctx.lootType,
        eatType = ctx.eatType,
        isDung = ctx.isDung == true,
        doubleClickRecipe = ctx.doubleClickRecipe,
        replaceOnUse = ctx.replaceOnUse,
        replaceOnCooked = ctx.replaceOnCooked,
        onCooked = ctx.onCooked,
        evolvedRecipe = ctx.evolvedRecipe,
        evolvedRecipeName = ctx.evolvedRecipeName,
        customEatSound = ctx.customEatSound,
        hunger = ctx.hunger,
        thirst = ctx.thirst,
        calories = ctx.calories,
        carbohydrates = ctx.carbohydrates,
        lipids = ctx.lipids,
        proteins = ctx.proteins,
        foodVariantEvidence = ctx.foodVariantEvidence,
        daysFresh = ctx.daysFresh,
        daysRotten = ctx.daysRotten,
        foodDaysFresh = ctx.foodDaysFresh,
        foodDaysRotten = ctx.foodDaysRotten,
        hasFoodNutritionEvidence = ctx.hasFoodNutritionEvidence == true,
        hasFoodSpoilageEvidence = ctx.hasFoodSpoilageEvidence == true,
        hasFoodRecipeEvidence = ctx.hasFoodRecipeEvidence == true,
        isCannedFood = ctx.isCannedFood == true,
        isPackaged = ctx.isPackaged == true,
        isCantEat = ctx.isCantEat == true,
        isCookable = ctx.isCookable == true,
        canAge = ctx.canAge == true,
        instanceCreated = ctx.instanceCreated == true,
        isFoodInstance = ctx.isFoodInstance == true,
        admissionAccepted = details.admissionAccepted == true,
        admissionReason = details.admissionReason or "",
        admissionVetoHits = Shared.copyArray(details.admissionVetoHits or {}),
        admissionSignalHits = Shared.copyArray(details.admissionSignalHits or {}),
        labelCorrectionAction = details.labelCorrectionAction or "",
        labelCorrectionFrom = details.labelCorrectionFrom or "",
        labelCorrectionTo = details.labelCorrectionTo or "",
        labelCorrectionReason = details.labelCorrectionReason or "",
        labelCorrectionHits = Shared.copyArray(details.labelCorrectionHits or {}),
        tags = Shared.copyArray(ctx.normalizedTagList or {}),
    }
end

function Audit.serializeFoodAudit(entries)
    local lines = {
        "{",
        "  \"generatedAt\": " .. Shared.jsonString(Shared.getTimestamp()) .. ",",
        "  \"signatureVersion\": " .. Shared.jsonString(Registry.SIGNATURE_VERSION) .. ",",
        "  \"genericFoodCount\": " .. tostring(#(entries or {})) .. ",",
        "  \"entries\": [",
    }

    for index, entry in ipairs(entries or {}) do
        lines[#lines + 1] = "    {"
        jsonField(lines, "fullType", Shared.jsonString(entry.fullType))
        jsonField(lines, "primary", Shared.jsonString(entry.primary))
        jsonField(lines, "path", Shared.jsonString(entry.path))
        jsonField(lines, "stage", Shared.jsonString(entry.stage))
        jsonField(lines, "source", Shared.jsonString(entry.source))
        jsonField(lines, "reason", Shared.jsonString(entry.reason))
        jsonField(lines, "displayCategory", Shared.jsonString(entry.displayCategory))
        jsonField(lines, "itemType", Shared.jsonString(entry.itemType))
        jsonField(lines, "description", Shared.jsonString(entry.description))
        jsonField(lines, "foodType", Shared.jsonString(entry.foodType))
        jsonField(lines, "lootType", Shared.jsonString(entry.lootType))
        jsonField(lines, "eatType", Shared.jsonString(entry.eatType))
        jsonField(lines, "isDung", jsonBool(entry.isDung))
        jsonField(lines, "doubleClickRecipe", Shared.jsonString(entry.doubleClickRecipe))
        jsonField(lines, "replaceOnUse", Shared.jsonString(entry.replaceOnUse))
        jsonField(lines, "replaceOnCooked", Shared.jsonString(entry.replaceOnCooked))
        jsonField(lines, "onCooked", Shared.jsonString(entry.onCooked))
        jsonField(lines, "evolvedRecipe", Shared.jsonString(entry.evolvedRecipe))
        jsonField(lines, "evolvedRecipeName", Shared.jsonString(entry.evolvedRecipeName))
        jsonField(lines, "customEatSound", Shared.jsonString(entry.customEatSound))
        jsonField(lines, "hunger", jsonNumber(entry.hunger))
        jsonField(lines, "thirst", jsonNumber(entry.thirst))
        jsonField(lines, "calories", jsonNumber(entry.calories))
        jsonField(lines, "carbohydrates", jsonNumber(entry.carbohydrates))
        jsonField(lines, "lipids", jsonNumber(entry.lipids))
        jsonField(lines, "proteins", jsonNumber(entry.proteins))
        local variantEvidence = entry.foodVariantEvidence or {}
        jsonField(lines, "foodVariantStatus", Shared.jsonString(variantEvidence.status))
        jsonField(lines, "foodVariantSource", Shared.jsonString(variantEvidence.sourceFullType))
        jsonField(lines, "foodVariantRelation", Shared.jsonString(variantEvidence.relation))
        jsonField(lines, "foodVariantConfidence", jsonNumber(variantEvidence.confidence))
        jsonField(lines, "foodVariantFields", jsonArray(variantEvidence.fields))
        jsonField(lines, "foodVariantCandidateCount", jsonNumber(#(variantEvidence.candidates or {})))
        jsonField(lines, "foodVariantConflictCount", jsonNumber(#(variantEvidence.conflicts or {})))
        jsonField(lines, "daysFresh", jsonNumber(entry.daysFresh))
        jsonField(lines, "daysRotten", jsonNumber(entry.daysRotten))
        jsonField(lines, "foodDaysFresh", jsonNumber(entry.foodDaysFresh))
        jsonField(lines, "foodDaysRotten", jsonNumber(entry.foodDaysRotten))
        jsonField(lines, "hasFoodNutritionEvidence", jsonBool(entry.hasFoodNutritionEvidence))
        jsonField(lines, "hasFoodSpoilageEvidence", jsonBool(entry.hasFoodSpoilageEvidence))
        jsonField(lines, "hasFoodRecipeEvidence", jsonBool(entry.hasFoodRecipeEvidence))
        jsonField(lines, "isCannedFood", jsonBool(entry.isCannedFood))
        jsonField(lines, "isPackaged", jsonBool(entry.isPackaged))
        jsonField(lines, "isCantEat", jsonBool(entry.isCantEat))
        jsonField(lines, "isCookable", jsonBool(entry.isCookable))
        jsonField(lines, "canAge", jsonBool(entry.canAge))
        jsonField(lines, "instanceCreated", jsonBool(entry.instanceCreated))
        jsonField(lines, "isFoodInstance", jsonBool(entry.isFoodInstance))
        jsonField(lines, "admissionAccepted", jsonBool(entry.admissionAccepted))
        jsonField(lines, "admissionReason", Shared.jsonString(entry.admissionReason))
        jsonField(lines, "admissionVetoHits", jsonArray(entry.admissionVetoHits))
        jsonField(lines, "admissionSignalHits", jsonArray(entry.admissionSignalHits))
        jsonField(lines, "labelCorrectionAction", Shared.jsonString(entry.labelCorrectionAction))
        jsonField(lines, "labelCorrectionFrom", Shared.jsonString(entry.labelCorrectionFrom))
        jsonField(lines, "labelCorrectionTo", Shared.jsonString(entry.labelCorrectionTo))
        jsonField(lines, "labelCorrectionReason", Shared.jsonString(entry.labelCorrectionReason))
        jsonField(lines, "labelCorrectionHits", jsonArray(entry.labelCorrectionHits))
        jsonField(lines, "tags", jsonArray(entry.tags), "")
        lines[#lines + 1] = "    }" .. (index < #entries and "," or "")
    end

    lines[#lines + 1] = "  ]"
    lines[#lines + 1] = "}"
    return table.concat(lines, "\n")
end

return Audit
