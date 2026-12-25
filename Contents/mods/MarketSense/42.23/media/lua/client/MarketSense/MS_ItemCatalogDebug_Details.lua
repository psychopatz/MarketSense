-- MarketSense ItemCatalogDebug detail summary and line builders.
local Taxonomy = require "MarketSense/MS_ItemCatalogDebug_Taxonomy"
local Query = require "MarketSense/MS_ItemCatalogDebug_Query"

MarketSense = MarketSense or {}

local tr = Taxonomy.tr
local lower = Taxonomy.lower
local appendUnique = Taxonomy.appendUnique
local categoryPath = Taxonomy.categoryPath
local safeItemDisplayName = Taxonomy.safeItemDisplayName

local function demandText(value)
    if value == nil then return "-" end
    return string.format("%.2f", tonumber(value) or 0)
end

local function formatSigned(value)
    value = tonumber(value)
    if value == nil or value == 0 then return nil end
    return string.format("%+g", value)
end

local function appendDetailLine(lines, labelKey, fallback, value)
    value = tostring(value or "")
    if value == "" then return end
    lines[#lines + 1] = {
        label = tr(labelKey, fallback),
        value = value,
    }
end

local function yieldSummary(details)
    local yield = details and details.yieldResolution
    if type(yield) ~= "table" then return nil end

    local status = lower(yield.status)
    local label = tr("UI_MarketSenseCatalog_YieldLabel", "Yield")
    if status == "resolved" then
        local outputs = {}
        for _, output in ipairs(yield.outputs or {}) do
            local quantity = tonumber(output.quantity) or 0
            local fullType = tostring(output.fullType or "?")
            outputs[#outputs + 1] = string.format("%g x %s", quantity, fullType)
        end
        if #outputs > 0 then
            local recipe = tostring(yield.recipe or "recipe")
            local suffix = yield.evaluation == "fallback" and " [fallback]" or ""
            return string.format("%s: %s -> %s%s", label, recipe,
                table.concat(outputs, ", "), suffix)
        end
    end

    if status == "ambiguous" or status == "unresolved" then
        local candidateNames = {}
        for _, candidate in ipairs(yield.candidates or {}) do
            local name = tostring(candidate.recipe or "")
            if name ~= "" and #candidateNames < 3 then
                candidateNames[#candidateNames + 1] = name
            end
        end
        local suffix = #candidateNames > 0
            and (": " .. table.concat(candidateNames, ", ")) or ""
        return string.format("%s: %s (%d candidates)%s", label,
            string.upper(status), tonumber(yield.candidateCount) or 0, suffix)
    end

    if status == "not_detected" then
        return string.format("%s: NOT_DETECTED (%d recipes, %d sources indexed)",
            label, tonumber(yield.recipeCount) or 0,
            tonumber(yield.sourceCount) or 0)
    end

    return string.format("%s: %s", label,
        status ~= "" and status or "not detected")
end

local function registryDetails(fullType)
    if fullType == "" or fullType == "?" then return nil end
    if not MarketSense or type(MarketSense.GetRegistryDetails) ~= "function" then
        return nil
    end
    local result = MarketSense.GetRegistryDetails(fullType)
    return type(result) == "table" and result or nil
end

local function baseItemSummary(details)
    local yield = details and details.yieldResolution
    if type(yield) ~= "table" or lower(yield.status) ~= "resolved" then
        return nil
    end

    local outputs = {}
    local catalogPriceLabel = tr("UI_MarketSenseCatalog_CatalogPriceLabel", "catalog price")
    for _, output in ipairs(yield.outputs or {}) do
        local quantity = tonumber(output.quantity) or 0
        local fullType = tostring(output.fullType or "?")
        local registry = registryDetails(fullType)
        local catalogPrice = tonumber(output.catalogPrice)
            or tonumber(output.price)
            or (registry and tonumber(registry.price))
        local priceText = catalogPrice ~= nil
            and string.format("%s=$%g", catalogPriceLabel, catalogPrice)
            or string.format("%s=?", catalogPriceLabel)
        outputs[#outputs + 1] = string.format("%g x %s [%s] (%s)",
            quantity, safeItemDisplayName(fullType), fullType, priceText)
    end

    if #outputs == 0 then return nil end
    return string.format("%s: %s",
        tr("UI_MarketSenseCatalog_BaseItemLabel", "Base item"),
        table.concat(outputs, ", "))
end

local function buildDetailLines(row, details)
    row = row or {}
    details = details or {}
    local heuristic = details.priceHeuristic or {}
    local market = details.marketPricing or {}
    local lines = {}

    local path = row.categoryPath
    if type(path) ~= "table" then path = categoryPath(row) end
    local classification = table.concat(path or {}, " > ")
    local rarity = details.rarity or row.rarity
    if rarity and tostring(rarity) ~= "" then
        classification = classification .. " | rarity=" .. tostring(rarity)
    end
    local themes = details.themes or row.themes
    if type(themes) == "table" and #themes > 0 then
        classification = classification .. " | themes=" .. table.concat(themes, ", ")
    elseif type(row.descriptorEvidence) == "table" then
        local themeNames = {}
        for _, evidence in ipairs(row.descriptorEvidence) do
            local tag = tostring(evidence.tag or "")
            if string.sub(tag, 1, 6) == "Theme." then
                appendUnique(themeNames, string.sub(tag, 7))
            end
        end
        if #themeNames > 0 then
            classification = classification .. " | themes=" .. table.concat(themeNames, ", ")
        end
    end
    appendDetailLine(lines, "UI_MarketSenseCatalog_DetailClassification",
        "Classification", classification)

    local model = tostring(heuristic.model or "")
    local role = tostring(heuristic.role or heuristic.marketRole or "")
    local state = tostring(heuristic.foodCondition or heuristic.freshnessState or "")
    local modelText = model ~= "" and model or "unknown"
    if role ~= "" then modelText = modelText .. " | role=" .. role end
    if state ~= "" then modelText = modelText .. " | state=" .. state end
    appendDetailLine(lines, "UI_MarketSenseCatalog_DetailPricingModel",
        "Pricing model", modelText)

    local heuristicParts = {}
    if heuristic.score ~= nil then
        heuristicParts[#heuristicParts + 1] = string.format("raw=%g", heuristic.score)
    end
    if heuristic.rationUnits ~= nil then
        heuristicParts[#heuristicParts + 1] = string.format("ration=%s",
            demandText(heuristic.rationUnits))
    end
    if heuristic.hungerChange ~= nil then
        heuristicParts[#heuristicParts + 1] = string.format("hunger=%s",
            demandText(heuristic.hungerChange))
    end
    if heuristic.thirstChange ~= nil then
        heuristicParts[#heuristicParts + 1] = string.format("thirst=%s",
            demandText(heuristic.thirstChange))
    end
    appendDetailLine(lines, "UI_MarketSenseCatalog_DetailHeuristic",
        "Heuristic score (not dollars)", table.concat(heuristicParts, " | "))

    local adjustmentParts = {}
    local band = heuristic.categoryBand
    if type(band) == "table" then
        adjustmentParts[#adjustmentParts + 1] = string.format(
            "band=%s $%g-$%g",
            tostring(band.category or row.category or "category"),
            tonumber(band.min) or 0, tonumber(band.max) or 0)
    end
    local additions = {
        { key = "categoryAdd", label = "category" },
        { key = "subcategoryAdd", label = "subcategory" },
        { key = "tagAdd", labelKey = "UI_MarketSenseCatalog_DetailThemeTag" },
        { key = "itemAdd", label = "item" },
    }
    for _, entry in ipairs(additions) do
        local value = formatSigned(market[entry.key])
        if value then
            local label = entry.label or tr(entry.labelKey)
            adjustmentParts[#adjustmentParts + 1] = label .. "=" .. value
        end
    end
    if market.variationMultiplier ~= nil then
        adjustmentParts[#adjustmentParts + 1] = string.format("variation=%.3fx",
            tonumber(market.variationMultiplier) or 1)
    end
    if heuristic.vesselName then
        local vesselParts = { tostring(heuristic.vesselName) }
        local vesselState = tostring(heuristic.vesselState or "")
        if vesselState ~= "" and vesselState ~= "none" then
            vesselParts[#vesselParts + 1] = vesselState
        end
        local vesselValue = tonumber(heuristic.vesselValue)
        if vesselValue ~= nil and vesselValue ~= 0 then
            vesselParts[#vesselParts + 1] = string.format("value=$%+g", vesselValue)
        end
        local vesselCapacity = tonumber(heuristic.vesselCapacity)
        if vesselCapacity ~= nil and vesselCapacity > 0 then
            vesselParts[#vesselParts + 1] = string.format("capacity=%g", vesselCapacity)
        end
        adjustmentParts[#adjustmentParts + 1] = tr(
            "UI_MarketSenseCatalog_DetailVessel", "Container value")
            .. "=" .. table.concat(vesselParts, ", ")
    end
    appendDetailLine(lines, "UI_MarketSenseCatalog_DetailAdjustments",
        "Price adjustments", table.concat(adjustmentParts, " | "))

    local evidenceParts = {}
    local yieldText = yieldSummary(details)
    if yieldText then evidenceParts[#evidenceParts + 1] = yieldText end
    local availability = details.availabilityStatus or details.availability
    if type(availability) == "table" then availability = availability.status end
    if availability and tostring(availability) ~= "" then
        evidenceParts[#evidenceParts + 1] = "availability=" .. tostring(availability)
    end
    appendDetailLine(lines, "UI_MarketSenseCatalog_DetailEvidence",
        "Evidence", table.concat(evidenceParts, " | "))

    local variant = heuristic.foodVariantEvidence
    if type(variant) == "table" and variant.sourceFullType then
        appendDetailLine(lines, "UI_MarketSenseCatalog_DetailVariant",
            "Nutrition source", string.format("%s (%s)",
                tostring(variant.sourceFullType),
                tostring(variant.relation or variant.status or "verified")))
    end
    appendDetailLine(lines, "UI_MarketSenseCatalog_DetailMathTrail",
        "Math trail", Query.buildMathTrail(row, details))
    return lines
end

return {
    yieldSummary = yieldSummary,
    baseItemSummary = baseItemSummary,
    buildDetailLines = buildDetailLines,
}
