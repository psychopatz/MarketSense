-- MarketSense ItemCatalogDebug presentation facade, filters, and row renderer.
local PC_Util = require "PsychopatzCore/Collections/PC_Util"
require "MarketSense/MS_PublicAPI"
require "PsychopatzCore/UI/PsychopatzUI"
local PriceFormatting = require "MarketSense/MS_ItemCatalogDebug_PriceFormatting"
local Taxonomy = require "MarketSense/MS_ItemCatalogDebug_Taxonomy"
local Details = require "MarketSense/MS_ItemCatalogDebug_Details"
local Query = require "MarketSense/MS_ItemCatalogDebug_Query"

local UI = PsychopatzCore.UI
local Theme = UI.Theme
local Layout = UI.Layout
local tr = Taxonomy.tr
local trFormat = Taxonomy.trFormat
local lower = Taxonomy.lower
local CATEGORY_ORDER = Taxonomy.CATEGORY_ORDER

local FILTER_KIND_ORDER = {
    all = 0,
    category = 1,
    subcategory = 2,
    theme = 3,
    origin = 4,
}

local function filterKey(kind, value)
    return lower(kind) .. "\31" .. lower(value)
end

local function addFilterOption(optionsByKey, kind, value, label)
    value = tostring(value or "")
    if value == "" then return end
    local key = filterKey(kind, value)
    if optionsByKey[key] then return end
    optionsByKey[key] = {
        key = key,
        kind = kind,
        value = value,
        label = label,
    }
end

local function compareFilterOptions(left, right)
    if left.kind ~= right.kind then
        return (FILTER_KIND_ORDER[left.kind] or 999)
            < (FILTER_KIND_ORDER[right.kind] or 999)
    end
    if left.kind == "category" and right.kind == "category" then
        local leftOrder = CATEGORY_ORDER[left.value] or 999
        local rightOrder = CATEGORY_ORDER[right.value] or 999
        if leftOrder ~= rightOrder then return leftOrder < rightOrder end
    end
    return lower(left.label) < lower(right.label)
end

local function buildFilterOptions(items)
    local optionsByKey = {}

    for _, row in ipairs(items or {}) do
        local path = row.categoryPath or Taxonomy.categoryPath(row)
        local category = tostring(row.category or path[1] or "Misc")
        if category ~= "" then
            addFilterOption(optionsByKey, "category", category,
                trFormat("UI_MarketSenseCatalog_FilterCategory",
                    "Category: %s", category))
        end

        local subcategory = Taxonomy.subcategoryValue(row)
        if subcategory then
            addFilterOption(optionsByKey, "subcategory", subcategory,
                trFormat("UI_MarketSenseCatalog_FilterSubcategory",
                    "Subcategory: %s", subcategory))
        end

        for _, theme in ipairs(Taxonomy.descriptorValuesForRow(row, "Theme", "theme")) do
            addFilterOption(optionsByKey, "theme", theme,
                trFormat("UI_MarketSenseCatalog_FilterTheme",
                    "Theme: %s", theme))
        end

        local origin = Taxonomy.originValue(row)
        if origin then
            addFilterOption(optionsByKey, "origin", origin,
                trFormat("UI_MarketSenseCatalog_FilterOrigin",
                    "Origin: %s", origin))
        end
    end

    local options = {
        {
            key = "all",
            kind = "all",
            value = "",
            label = tr("UI_MarketSenseCatalog_FilterAll", "All market items"),
        },
    }
    for _, option in pairs(optionsByKey) do
        options[#options + 1] = option
    end

    PC_Util.sort(options, compareFilterOptions)
    return options
end

local function matchesFilter(row, filter)
    if type(filter) ~= "table" or filter.kind == nil
        or filter.kind == "all" then
        return true
    end

    local kind = tostring(filter.kind)
    local value = lower(filter.value)
    if value == "" then return true end

    if kind == "category" then
        return lower(row and row.category) == value
    elseif kind == "subcategory" then
        return lower(Taxonomy.subcategoryValue(row)) == value
    elseif kind == "theme" then
        for _, theme in ipairs(Taxonomy.descriptorValuesForRow(row, "Theme", "theme")) do
            if lower(theme) == value then return true end
        end
        return false
    elseif kind == "origin" then
        return lower(Taxonomy.originValue(row)) == value
    end
    return true
end

local function displayTags(row)
    row = row or {}
    local values = {}
    local category = Taxonomy.categoryDescription(row)
    if category ~= "" then
        values[#values + 1] = tr("UI_MarketSenseCatalog_DescriptionCategory",
            "Category") .. ": " .. category
    end

    local craft = Taxonomy.labeledDescriptor(row, "Craft", "craft",
        "UI_MarketSenseCatalog_DescriptionCraft", "Craft")
    if craft then values[#values + 1] = craft end

    local rarity = Taxonomy.labeledDescriptor(row, "Rarity", "rarity",
        "UI_MarketSenseCatalog_DescriptionRarity", "Rarity")
    if rarity then values[#values + 1] = rarity end

    local tier = Taxonomy.labeledDescriptor(row, "Tier", "tier",
        "UI_MarketSenseCatalog_DescriptionTier", "Tier")
    if tier then values[#values + 1] = tier end

    local trade = Taxonomy.labeledDescriptor(row, "Trade", "trade",
        "UI_MarketSenseCatalog_DescriptionTrade", "Trade")
    if trade then values[#values + 1] = trade end

    local theme = Taxonomy.labeledDescriptor(row, "Theme", "themes",
        "UI_MarketSenseCatalog_DescriptionTheme", "Theme")
    if theme then values[#values + 1] = theme end

    local origin = Taxonomy.labeledDescriptor(row, "Origin", "origin",
        "UI_MarketSenseCatalog_DescriptionOrigin", "Origin")
    if not origin then
        local source = Taxonomy.displaySource(row)
        if source ~= "" then
            origin = tr("UI_MarketSenseCatalog_DescriptionOrigin", "Origin")
                .. ": " .. source
        end
    end
    if origin then values[#values + 1] = origin end

    return table.concat(values, " | ")
end

local function joinText(values, separator)
    local result = {}
    for _, value in ipairs(values or {}) do
        if value ~= nil then result[#result + 1] = tostring(value) end
    end
    return table.concat(result, separator or " ")
end

local function rowSearchText(row)
    local values = {
        row.fullType, row.displayName, row.category, row.primary,
        row.sourceModId, row.sourceModName,
        joinText(row.tags, " "),
        joinText(row.expandedTags, " "),
    }
    return lower(joinText(values, " "))
end

local function buildDetailSubtext(details)
    local baseText = Details.baseItemSummary(details)
    local yieldText = Details.yieldSummary(details)
    local heuristicText = PriceFormatting.priceHeuristicSummary(details)
    local marketText = PriceFormatting.marketModifierSummary(details)
    local descriptorText = PriceFormatting.descriptorSummary(details)
    local diagnostics
    if yieldText and heuristicText then
        local model = details and details.priceHeuristic
            and tostring(details.priceHeuristic.model or "") or ""
        if model == "tool_v2" or model == "weapon_v2" then
            diagnostics = heuristicText .. " | " .. yieldText
        else
            diagnostics = yieldText .. " | " .. heuristicText
        end
    else
        diagnostics = yieldText or heuristicText
    end
    if marketText and diagnostics then
        diagnostics = diagnostics .. " | " .. marketText
    elseif marketText then
        diagnostics = marketText
    end
    if descriptorText and diagnostics then
        diagnostics = diagnostics .. " | " .. descriptorText
    elseif descriptorText then
        diagnostics = descriptorText
    end
    if baseText and diagnostics then return baseText .. " | " .. diagnostics end
    return baseText or diagnostics
end

local function drawMarketItemRow(list, y, entry, alternate)
    local row = entry.item.item
    local height = entry.height or list.itemheight
    UI.DrawListSelection(list, y, height,
        list.selected == entry.index, alternate)

    UI.ImageResolver.DrawItemIcon(list, row.fullType, 8, y + 5, 34, 34, 1)

    local right = list:getWidth() - 12
    local priceText = string.format("$%d", math.floor(tonumber(row.price) or 0))
    local badgeWidth = Theme.TextWidth(UIFont.Small, priceText) + 12
    UI.DrawBadge(list, priceText, right, y + 7, "success")

    local x = 52
    local titleWidth = math.max(40, right - badgeWidth - x - 10)
    local title = Layout.Ellipsize(row.displayName or row.fullType,
        UIFont.Small, titleWidth)
    local subtitle = Layout.Ellipsize(row._displayTags or displayTags(row),
        UIFont.Small, titleWidth)
    local text = Theme.colors.text
    local muted = Theme.colors.textMuted
    list:drawText(title, x, y + 6, text.r, text.g, text.b, text.a, UIFont.Small)
    list:drawText(subtitle, x, y + 24,
        muted.r, muted.g, muted.b, muted.a, UIFont.Small)
    return y + height
end

return {
    CATEGORY_ORDER = CATEGORY_ORDER,
    tr = tr,
    trFormat = trFormat,
    lower = lower,
    timestampMs = Taxonomy.timestampMs,
    categoryPath = Taxonomy.categoryPath,
    buildFilterOptions = buildFilterOptions,
    matchesFilter = matchesFilter,
    buildOriginOptions = Query.buildOriginOptions,
    matchesOriginSelection = Query.matchesOriginSelection,
    parseSearchQuery = Query.parseSearchQuery,
    matchesSearchQuery = Query.matchesSearchQuery,
    buildModHealthStrip = Query.buildModHealthStrip,
    buildMathTrail = Query.buildMathTrail,
    safeItemDisplayName = Taxonomy.safeItemDisplayName,
    displayTags = displayTags,
    categoryDescription = Taxonomy.categoryDescription,
    rowSearchText = rowSearchText,
    yieldSummary = Details.yieldSummary,
    baseItemSummary = Details.baseItemSummary,
    priceHeuristicSummary = PriceFormatting.priceHeuristicSummary,
    marketModifierSummary = PriceFormatting.marketModifierSummary,
    descriptorSummary = PriceFormatting.descriptorSummary,
    buildDetailSubtext = buildDetailSubtext,
    buildDetailLines = Details.buildDetailLines,
    drawMarketItemRow = drawMarketItemRow,
}
