-- MarketSense ItemCatalogDebug taxonomy, display tags, and filter helpers.
local Translation = require "MarketSense/MS_Translation"

MarketSense = MarketSense or {}

local CATEGORY_ORDER = {
    Food = 1,
    Weapon = 2,
    Resource = 3,
    Tool = 4,
    Container = 5,
    Clothing = 6,
    Medical = 7,
    Electronics = 8,
    Literature = 9,
    Building = 10,
    Misc = 11,
}

local TEXT_FALLBACKS = {
    UI_MarketSenseCatalog_Title = "Item Catalog & Evaluator",
    UI_MarketSenseCatalog_ToolTitle = "Item Catalog & Evaluator",
    UI_MarketSenseCatalog_ToolDescription = "Display every available MarketSense item by taxonomy and test its runtime evaluator.",
    UI_MarketSenseCatalog_Collapse = "Collapse all",
    UI_MarketSenseCatalog_Expand = "Expand all",
    UI_MarketSenseCatalog_Refresh = "Refresh catalog",
    UI_MarketSenseCatalog_Generate = "Generate MarketSense catalog",
    UI_MarketSenseCatalog_Filter = "Filter taxonomy",
    UI_MarketSenseCatalog_FilterAll = "All market items",
    UI_MarketSenseCatalog_FilterCategory = "Category: %s",
    UI_MarketSenseCatalog_FilterSubcategory = "Subcategory: %s",
    UI_MarketSenseCatalog_FilterTheme = "Theme: %s",
    UI_MarketSenseCatalog_FilterOrigin = "Origin: %s",
    UI_MarketSenseCatalog_BaseItemLabel = "Base item",
    UI_MarketSenseCatalog_CatalogPriceLabel = "catalog price",
    UI_MarketSenseCatalog_SelectedHeader = "%s  |  Catalog price: $%d  |  %s",
    UI_MarketSenseCatalog_DetailClassification = "Classification",
    UI_MarketSenseCatalog_DetailPricingModel = "Pricing model",
    UI_MarketSenseCatalog_DetailHeuristic = "Heuristic score (not dollars)",
    UI_MarketSenseCatalog_DetailAdjustments = "Price adjustments",
    UI_MarketSenseCatalog_DetailVessel = "Container value",
    UI_MarketSenseCatalog_DetailThemeTag = "theme/tag",
    UI_MarketSenseCatalog_DetailEvidence = "Evidence",
    UI_MarketSenseCatalog_DetailVariant = "Nutrition source",
    UI_MarketSenseCatalog_DescriptionCategory = "Category",
    UI_MarketSenseCatalog_DescriptionQuality = "Quality",
    UI_MarketSenseCatalog_DescriptionRarity = "Rarity",
    UI_MarketSenseCatalog_DescriptionTheme = "Theme",
    UI_MarketSenseCatalog_DescriptionOrigin = "Origin",
}

local DISPLAY_NAME_CACHE = {}

local function tr(key, fallback)
    return Translation.GetKey(key, fallback or TEXT_FALLBACKS[key] or key)
end

local function trFormat(key, fallback, ...)
    -- Format here so a literal "%s" never leaks on different PZ getText signatures.
    local template = tr(key, fallback)
    local formatted, result = pcall(string.format, template, ...)
    return formatted and result or tostring(template)
end

local function lower(value)
    return string.lower(tostring(value or ""))
end

local function timestampMs()
    if type(getTimestampMs) ~= "function" then return nil end
    return tonumber(getTimestampMs())
end

local function contains(list, value)
    for _, existing in ipairs(list or {}) do
        if existing == value then return true end
    end
    return false
end

local function appendUnique(list, value)
    value = tostring(value or "")
    if value ~= "" and not contains(list, value) then
        list[#list + 1] = value
    end
end

local function shortToken(token, root)
    token = tostring(token or "")
    root = tostring(root or "")
    if token == root then return root end
    if root ~= "" and string.sub(token, 1, #root) == root then
        token = string.sub(token, #root + 1)
    end
    return token ~= "" and token or root
end

local function tagList(row)
    return row.expandedTags or row.tags or {}
end

local function hasToken(row, token)
    if row.primary == token then return true end
    for _, value in ipairs(tagList(row)) do
        if tostring(value) == token then return true end
    end
    return false
end

local function categoryPath(row)
    local root = tostring(row.category or "Misc")
    local primary = tostring(row.primary or "")
    local path = { root }
    local flat = {}
    local seen = {}

    for _, value in ipairs(tagList(row)) do
        local token = tostring(value or "")
        if token ~= "" and not string.find(token, ".", 1, true)
            and not seen[token]
        then
            seen[token] = true
            flat[#flat + 1] = token
        end
    end

    -- Expanded tags are leaf-first; reverse for visual path without leaf subtype.
    for index = #flat, 1, -1 do
        local token = flat[index]
        if token ~= root and token ~= primary then
            local label = shortToken(token, root)
            if label ~= root then appendUnique(path, label) end
        end
    end

    if root == "Weapon" then
        local ammo = string.sub(primary, 1, 4) == "Ammo"
            or hasToken(row, "Ammo")
            or hasToken(row, "AmmoBox")
            or hasToken(row, "AmmoCarton")
            or hasToken(row, "AmmoMag")
        local firearm = string.sub(primary, 1, 7) == "Firearm"
            or hasToken(row, "Firearm")
        local ranged = contains(path, "Ranged")

        if ammo then
            if not ranged then table.insert(path, 2, "Ranged") end
            appendUnique(path, "Ammo")
        elseif firearm then
            if not ranged then table.insert(path, 2, "Ranged") end
            appendUnique(path, "Firearm")
        elseif #path == 1 and primary ~= "" then
            appendUnique(path, shortToken(primary, root))
        end
    end

    if #path == 1 and primary ~= "" and MarketSense.TagMapper
        and type(MarketSense.TagMapper.getDefinition) == "function"
    then
        local definition = MarketSense.TagMapper.getDefinition(primary)
        local subcategory = definition and definition.subcategory or nil
        if subcategory and subcategory ~= "" and subcategory ~= "Root"
            and subcategory ~= "General"
        then
            appendUnique(path, subcategory)
        end
    end

    return path
end

local function safeItemDisplayName(fullType)
    local cached = DISPLAY_NAME_CACHE[fullType]
    if cached then return cached end
    if type(getItemDisplayName) == "function" then
        local value = getItemDisplayName(fullType)
        if value and tostring(value) ~= "" then
            local result = tostring(value)
            DISPLAY_NAME_CACHE[fullType] = result
            return result
        end
    end
    local name = string.match(tostring(fullType or ""), "[^%.]+$")
    name = name or tostring(fullType or "-")
    DISPLAY_NAME_CACHE[fullType] = name
    return name
end

local function displaySource(row)
    local source = tostring(row.sourceModId or row.sourceModName or "")
    if source == "Vanilla" or source == "Base"
        or source == "Project Zomboid (Vanilla)"
    then
        return "Vanilla"
    end
    return source
end

local function subcategoryValue(row)
    local path = row and (row.categoryPath or categoryPath(row)) or {}
    local category = tostring(row.category or path[1] or "Misc")
    local value = tostring(row.subcategory or path[2] or "")
    if value == "" or value == "Root" or value == "General" then
        return nil
    end
    if string.sub(value, 1, #category + 1) == category .. "." then
        return value
    end
    return category .. "." .. value
end

local function descriptorValuesForRow(row, prefix, field)
    local values = {}
    local seen = {}
    local function append(value)
        value = tostring(value or "")
        if value ~= "" and not seen[lower(value)] then
            seen[lower(value)] = true
            values[#values + 1] = value
        end
    end

    local fields = type(field) == "table" and field or { field }
    for _, fieldName in ipairs(fields) do
        if row and fieldName and row[fieldName] ~= nil then
            if type(row[fieldName]) == "table" then
                for _, value in ipairs(row[fieldName]) do append(value) end
            else
                append(row[fieldName])
            end
        end
    end

    local marker = tostring(prefix or "") .. "."
    for _, tag in ipairs(tagList(row)) do
        local text = tostring(tag or "")
        if string.sub(text, 1, #marker) == marker then
            append(string.sub(text, #marker + 1))
        end
    end
    return values
end

local function validTaxonomyPart(value)
    value = tostring(value or "")
    return value ~= "" and value ~= "Root" and value ~= "General"
end

local function normalizeTaxonomyPart(value, category)
    value = tostring(value or "")
    category = tostring(category or "")
    if category ~= "" and string.sub(value, 1, #category + 1)
        == category .. "." then
        value = string.sub(value, #category + 2)
    end
    return value
end

local function prettyTaxonomyPart(value)
    value = tostring(value or "")
    value = string.gsub(value, "([a-z0-9])([A-Z])", "%1 %2")
    value = string.gsub(value, "([A-Z]+)([A-Z][a-z])", "%1 %2")
    value = string.gsub(value, "[_%-]+", " ")
    return value
end

local function categoryDescription(row)
    row = row or {}
    local path = row.categoryPath
    if type(path) ~= "table" then path = categoryPath(row) end

    local values = {}
    for _, value in ipairs(path or {}) do
        if validTaxonomyPart(value) then appendUnique(values, value) end
    end

    local category = tostring(row.category or values[1] or "Misc")
    local subcategory = normalizeTaxonomyPart(row.subcategory, category)
    if validTaxonomyPart(subcategory) then
        appendUnique(values, subcategory)
    end

    local leaf = normalizeTaxonomyPart(row.leaf, category)
    if validTaxonomyPart(leaf) then
        appendUnique(values, leaf)
    end

    if #values == 0 then appendUnique(values, category) end
    if #values == 1 then
        local primary = tostring(row.primary or "")
        local candidates = { category, subcategory }
        for _, prefix in ipairs(candidates) do
            prefix = tostring(prefix or "")
            if prefix ~= "" and #primary > #prefix
                and string.sub(primary, 1, #prefix) == prefix
            then
                appendUnique(values, string.sub(primary, #prefix + 1))
                break
            end
        end
    end

    local displayValues = {}
    for _, value in ipairs(values) do
        displayValues[#displayValues + 1] = prettyTaxonomyPart(value)
    end
    return table.concat(displayValues, " > ")
end

local function labeledDescriptor(row, prefix, field, labelKey, fallback)
    local values = descriptorValuesForRow(row, prefix, field)
    if #values == 0 then return nil end
    local displayValues = {}
    for _, value in ipairs(values) do
        displayValues[#displayValues + 1] = prettyTaxonomyPart(value)
    end
    return tr(labelKey, fallback) .. ": " .. table.concat(displayValues, ", ")
end

local function originValue(row)
    local value = row and row.origin or nil
    if value == nil or tostring(value) == "" then
        value = row and (row.sourceModId or row.sourceModName) or nil
    end
    value = tostring(value or "")
    return value ~= "" and value or nil
end

return {
    CATEGORY_ORDER = CATEGORY_ORDER,
    tr = tr,
    trFormat = trFormat,
    lower = lower,
    timestampMs = timestampMs,
    appendUnique = appendUnique,
    categoryPath = categoryPath,
    subcategoryValue = subcategoryValue,
    descriptorValuesForRow = descriptorValuesForRow,
    labeledDescriptor = labeledDescriptor,
    originValue = originValue,
    displaySource = displaySource,
    safeItemDisplayName = safeItemDisplayName,
    categoryDescription = categoryDescription,
}
