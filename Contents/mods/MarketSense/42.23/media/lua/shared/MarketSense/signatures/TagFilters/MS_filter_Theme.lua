-- Applies independent, evidence-backed Theme descriptor overlay tags.
local Rules = require "MarketSense/signatures/TagFilters/MS_filter_Theme_Rules"
local H = require "MarketSense/signatures/TagFilters/MS_filter_Theme_Helpers"

MarketSense = MarketSense or {}
MarketSense.Filters = MarketSense.Filters or {}
MarketSense.Filters.Theme = MarketSense.Filters.Theme or {}

local Filter = MarketSense.Filters.Theme

-- apply(ctx, result) — mutates result.tags in-place, returns result.
function Filter.apply(ctx, result)
    result = result or {}
    local tags = result.tags or {}
    local hasExplicitTheme = false
    for _, tag in ipairs(tags) do
        if string.sub(tostring(tag), 1, 6) == "Theme." then
            hasExplicitTheme = true
            break
        end
    end
    if hasExplicitTheme and result.details and result.details.source == "item_override" then
        for _, tag in ipairs(tags) do
            if string.sub(tostring(tag), 1, 6) == "Theme." then
                H.addEvidence(result, tostring(tag), "item_override", tostring(tag), 1.0)
            end
        end
    end

    for _, rule in ipairs(Rules.TEXT_RULES) do
        local matched, field, term = H.hasTerm(ctx, rule.terms, Rules.TEXT_FIELDS)
        if matched and rule.tag == "Theme.Survival" and term == "backpack" then
            local negativeField, negativeTerm = H.findTerm(ctx,
                { "nobackpack", "scba_nobackpack" }, Rules.TEXT_FIELDS)
            if negativeField then
                H.addRejected(result, rule.tag, negativeField, negativeTerm,
                    "explicit no-backpack variant")
                matched = false
            end
        end
        if matched and not H.hasTag(tags, rule.tag) then
            tags[#tags + 1] = rule.tag
            H.addEvidence(result, rule.tag, field, term, 0.84)
        end
    end

    for _, rule in ipairs(Rules.MATERIAL_RULES) do
        local matched, field, term = H.hasTerm(ctx, rule.terms, Rules.MATERIAL_FIELDS)
        if matched and not H.hasTag(tags, rule.tag) then
            tags[#tags + 1] = rule.tag
            H.addEvidence(result, rule.tag, field, term, 0.88)
        end
    end

    local insulation, insulationMeasured = H.measuredValue(ctx, "insulation", "insulationAvailable")
    local windResistance, windMeasured = H.measuredValue(ctx, "windResistance", "windResistanceAvailable")
    local waterResistance = H.number(ctx and ctx.waterResistance, nil)
    local clothingContext = H.isClothingContext(ctx)
    local winterInsulationThreshold = H.configuredPricingValue(
        "PriceThemeWinterMinInsulation", "clothingPricing",
        "winterMinInsulation", 0.75)
    local winterWindThreshold = H.configuredPricingValue(
        "PriceThemeWinterMinWindResistance", "clothingPricing",
        "winterMinWindResistance", 0.75)
    local winterByInsulation = insulationMeasured and insulation >= winterInsulationThreshold
    local winterByWind = windMeasured and windResistance >= winterWindThreshold
    if clothingContext and (winterByInsulation or winterByWind)
        and not H.hasTag(tags, "Theme.Winter")
    then
        local winterField = winterByInsulation and "insulation" or "windResistance"
        local winterValue = winterByInsulation and insulation or windResistance
        local winterThreshold = winterByInsulation
            and winterInsulationThreshold or winterWindThreshold
        tags[#tags + 1] = "Theme.Winter"
        H.addEvidence(result, "Theme.Winter", winterField,
            ">= " .. tostring(winterThreshold), 0.92, {
                value = winterValue,
                threshold = winterThreshold,
                operator = ">=",
                insulation = insulation,
                windResistance = windResistance,
                insulationThreshold = winterInsulationThreshold,
                windResistanceThreshold = winterWindThreshold,
            })
    end
    if clothingContext and (winterByInsulation or winterByWind)
        and not H.hasTag(tags, "Theme.Thermal")
    then
        tags[#tags + 1] = "Theme.Thermal"
        H.addEvidence(result, "Theme.Thermal", "numeric_clothing_protection",
            winterByInsulation and "insulation" or "windResistance", 0.92, {
                value = winterByInsulation and insulation or windResistance,
                threshold = winterByInsulation
                    and winterInsulationThreshold or winterWindThreshold,
                operator = ">=",
                insulation = insulation,
                windResistance = windResistance,
                insulationThreshold = winterInsulationThreshold,
                windResistanceThreshold = winterWindThreshold,
            })
    end

    local summerField, summerTerm = H.findTerm(ctx, Rules.SUMMER_TERMS, Rules.TEXT_FIELDS)
    local summerInsulationThreshold = H.configuredPricingValue(
        "PriceThemeSummerMaxInsulation", "clothingPricing",
        "summerMaxInsulation", 0.25)
    local summerWindThreshold = H.configuredPricingValue(
        "PriceThemeSummerMaxWindResistance", "clothingPricing",
        "summerMaxWindResistance", 0.25)
    local lowInsulation = insulationMeasured and insulation <= summerInsulationThreshold
    local lowWind = not windMeasured or windResistance <= summerWindThreshold
    local summerNumeric = clothingContext and lowInsulation and lowWind
    if clothingContext and (summerField ~= nil or summerNumeric)
        and not H.hasTag(tags, "Theme.Summer")
        and not H.hasTag(tags, "Theme.Winter")
        and not H.hasTag(tags, "Theme.Thermal")
    then
        tags[#tags + 1] = "Theme.Summer"
        if summerField ~= nil then
            H.addEvidence(result, "Theme.Summer", summerField, summerTerm, 0.91)
        else
            H.addEvidence(result, "Theme.Summer", "insulation", "<= " .. tostring(summerInsulationThreshold),
                0.90, {
                    value = insulation,
                    threshold = summerInsulationThreshold,
                    operator = "<=",
                    windResistance = windResistance,
                    windResistanceThreshold = summerWindThreshold,
                })
        end
    end

    local rainField, rainTerm = H.findTerm(ctx, Rules.RAIN_TERMS, Rules.TEXT_FIELDS)
    local rainThreshold = H.configuredPricingValue(
        "PriceThemeRainMinWaterResistance", "clothingPricing",
        "rainMinWaterResistance", 0.50)
    local rainNumeric = clothingContext and waterResistance ~= nil
        and waterResistance >= rainThreshold
    if rainField ~= nil or rainNumeric then
        if not H.hasTag(tags, "Theme.Rain") then
            tags[#tags + 1] = "Theme.Rain"
            if rainField ~= nil then
                H.addEvidence(result, "Theme.Rain", rainField, rainTerm, 0.91)
            else
                H.addEvidence(result, "Theme.Rain", "waterResistance",
                    ">= " .. tostring(rainThreshold), 0.92, {
                        value = waterResistance,
                        threshold = rainThreshold,
                        operator = ">=",
                    })
            end
        end
    end

    local swimwearResultToken = H.findResultToken(result, Rules.SWIMWEAR_TOKENS)
    local swimwearContextToken = H.findContextToken(ctx, Rules.SWIMWEAR_TOKENS)
    local swimwearField, swimwearTerm = H.findTerm(ctx, Rules.SWIMWEAR_TERMS, Rules.TEXT_FIELDS)
    if swimwearResultToken ~= nil then
        H.addSignalTheme(result, tags, "Theme.Swimwear", "classification", swimwearResultToken, 0.96)
    elseif swimwearContextToken ~= nil then
        H.addSignalTheme(result, tags, "Theme.Swimwear", "script_tags", swimwearContextToken, 0.94)
    elseif swimwearField ~= nil then
        H.addSignalTheme(result, tags, "Theme.Swimwear", swimwearField, swimwearTerm, 0.91)
    end

    local growingResultToken = H.findResultToken(result, Rules.GROWING_TOKENS)
    local growingContextToken = H.findContextToken(ctx, Rules.GROWING_TOKENS)
    local growingCategory = tostring(ctx and ctx.displayCategoryToken or "")
    local growingItemType = tostring(ctx and ctx.itemTypeToken or "")
    local growingField, growingTerm = H.findTerm(ctx, Rules.GROWING_TERMS, Rules.TEXT_FIELDS)
    if growingResultToken ~= nil then
        H.addSignalTheme(result, tags, "Theme.GrowingSeason", "classification", growingResultToken, 0.97)
    elseif growingContextToken ~= nil then
        H.addSignalTheme(result, tags, "Theme.GrowingSeason", "script_tags", growingContextToken, 0.95)
    elseif growingCategory == "gardening" or growingCategory == "farming"
        or growingCategory == "agriculture" or growingItemType == "gardening"
        or growingItemType == "farming"
    then
        H.addSignalTheme(result, tags, "Theme.GrowingSeason", "displayCategory",
            growingCategory ~= "" and growingCategory or growingItemType, 0.93)
    elseif growingField ~= nil then
        H.addSignalTheme(result, tags, "Theme.GrowingSeason", growingField, growingTerm, 0.89)
    end

    local huntingResultToken = H.findResultToken(result, Rules.HUNTING_TOKENS)
    local huntingContextToken = H.findContextToken(ctx, Rules.HUNTING_TOKENS)
    local huntingCategory = tostring(ctx and ctx.displayCategoryToken or "")
    local huntingField, huntingTerm = H.findTerm(ctx, Rules.HUNTING_TERMS, Rules.TEXT_FIELDS)
    if huntingResultToken ~= nil then
        H.addSignalTheme(result, tags, "Theme.HuntingSeason", "classification", huntingResultToken, 0.97)
    elseif huntingContextToken ~= nil then
        H.addSignalTheme(result, tags, "Theme.HuntingSeason", "script_tags", huntingContextToken, 0.95)
    elseif huntingCategory == "hunting" or huntingCategory == "trapping" then
        H.addSignalTheme(result, tags, "Theme.HuntingSeason", "displayCategory", huntingCategory, 0.94)
    elseif huntingField ~= nil then
        H.addSignalTheme(result, tags, "Theme.HuntingSeason", huntingField, huntingTerm, 0.90)
    end

    local fishingResultToken = H.findResultToken(result, Rules.FISHING_TOKENS)
    local fishingContextToken = H.findContextToken(ctx, Rules.FISHING_TOKENS)
    local fishingCategory = tostring(ctx and ctx.displayCategoryToken or "")
    local fishingField, fishingTerm = H.findTerm(ctx, Rules.FISHING_TERMS, Rules.TEXT_FIELDS)
    if fishingResultToken ~= nil then
        H.addSignalTheme(result, tags, "Theme.FishingSeason", "classification", fishingResultToken, 0.97)
    elseif fishingContextToken ~= nil then
        H.addSignalTheme(result, tags, "Theme.FishingSeason", "script_tags", fishingContextToken, 0.95)
    elseif ctx and ctx.isFishingLure == true then
        H.addSignalTheme(result, tags, "Theme.FishingSeason", "isFishingLure", "true", 0.99)
    elseif fishingCategory == "fishing" then
        H.addSignalTheme(result, tags, "Theme.FishingSeason", "displayCategory", fishingCategory, 0.94)
    elseif fishingField ~= nil then
        H.addSignalTheme(result, tags, "Theme.FishingSeason", fishingField, fishingTerm, 0.90)
    end

    local holidayResultToken = H.findResultToken(result, Rules.HOLIDAY_TOKENS)
    local holidayContextToken = H.findContextToken(ctx, Rules.HOLIDAY_TOKENS)
    local holidayField, holidayTerm = H.findTerm(ctx, Rules.HOLIDAY_TERMS, Rules.TEXT_FIELDS)
    if holidayResultToken ~= nil then
        H.addSignalTheme(result, tags, "Theme.Holiday", "classification", holidayResultToken, 0.96)
    elseif holidayContextToken ~= nil then
        H.addSignalTheme(result, tags, "Theme.Holiday", "script_tags", holidayContextToken, 0.95)
    elseif holidayField ~= nil then
        H.addSignalTheme(result, tags, "Theme.Holiday", holidayField, holidayTerm, 0.90)
    end

    if H.isFoodContext(ctx) then
        H.addNumericTheme(ctx, result, tags, "Theme.HighCalorie", "calories",
            H.configuredThreshold("PriceThemeHighCalorieThreshold", "highCalorieThreshold", 300), 0.96)
        H.addNumericTheme(ctx, result, tags, "Theme.HighFat", "lipids",
            H.configuredThreshold("PriceThemeHighFatThreshold", "highFatThreshold", 20), 0.95)
        H.addNumericTheme(ctx, result, tags, "Theme.HighProtein", "proteins",
            H.configuredThreshold("PriceThemeHighProteinThreshold", "highProteinThreshold", 20), 0.95)
        H.addNumericTheme(ctx, result, tags, "Theme.HighCarbohydrate", "carbohydrates",
            H.configuredThreshold("PriceThemeHighCarbohydrateThreshold", "highCarbohydrateThreshold", 30), 0.95)

        local thirstChange = H.foodValue(ctx, "thirstChange")
        local hydrationThreshold = H.configuredThreshold("PriceThemeHydrationThreshold", "hydrationThreshold", 0.10)
        local thirstThreshold = H.configuredThreshold("PriceThemeThirstThreshold", "thirstThreshold", 0.10)
        if thirstChange ~= nil and thirstChange <= -hydrationThreshold
            and not H.hasTag(tags, "Theme.Hydrating")
        then
            tags[#tags + 1] = "Theme.Hydrating"
            H.addEvidence(result, "Theme.Hydrating", "thirstChange",
                "<= -" .. tostring(hydrationThreshold), 0.97, {
                    value = thirstChange, threshold = hydrationThreshold, operator = "<=",
                })
        elseif thirstChange ~= nil and thirstChange >= thirstThreshold
            and not H.hasTag(tags, "Theme.ThirstInducing")
        then
            tags[#tags + 1] = "Theme.ThirstInducing"
            H.addEvidence(result, "Theme.ThirstInducing", "thirstChange",
                ">= " .. tostring(thirstThreshold), 0.97, {
                    value = thirstChange, threshold = thirstThreshold, operator = ">=",
                })
        end
    end

    local communicationField, communicationTerm = nil, nil
    local deviceData = type(ctx and ctx.deviceData) == "table" and ctx.deviceData or nil
    local deviceAvailable = ctx and ctx.deviceDataAvailable == true or deviceData ~= nil
    if deviceAvailable then
        if deviceData and deviceData.isTwoWay == true then
            communicationField, communicationTerm = "deviceData.isTwoWay", "true"
        end
    else
        communicationField, communicationTerm = H.findTerm(ctx, Rules.COMMUNICATION_TERMS, Rules.TEXT_FIELDS)
    end
    if communicationField and not H.hasTag(tags, "Theme.Communication") then
        tags[#tags + 1] = "Theme.Communication"
        H.addEvidence(result, "Theme.Communication", communicationField,
            communicationTerm, deviceAvailable and 0.99 or 0.82)
    end

    result.tags = tags
    return result
end

return Filter
