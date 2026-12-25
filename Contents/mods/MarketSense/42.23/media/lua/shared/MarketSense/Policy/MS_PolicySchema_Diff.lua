-- MarketSense PolicySchema sparse diff summary and display formatting.
local PC_Util = require "PsychopatzCore/Collections/PC_Util"

local Diff = {}

local function _sortDiffEntry(a, b)
    if a.section ~= b.section then return a.section < b.section end
    return tostring(a.key or "") < tostring(b.key or "")
end

local GLOBAL_LABELS = {
    economyPreset              = { title = "Economy Preset",              unit = "preset", default = 1 },
    globalPricePercent         = { title = "Global Item Prices",          unit = "%",      default = 100 },
    globalStockPercent         = { title = "Global Trader Stock",         unit = "%",      default = 100 },
    rareItemPremiumPercent     = { title = "Rare & Luxury Premium",       unit = "%",      default = 100 },
    usedConditionImpactPercent = { title = "Used & Damaged Value Impact", unit = "%",      default = 100 },
    priceVariationPercent      = { title = "Per-Save Price Variation",    unit = "%",      default = 8 },
    priceVariationSeed         = { title = "Price Variation Seed",        unit = "",       default = 1 },
}

local function formatModifierSummary(rule)
    local parts = {}
    if rule.disabled == true then parts[#parts + 1] = "DISABLED" end
    if rule.price ~= nil then parts[#parts + 1] = "Exact $" .. tostring(rule.price) end
    if rule.pricePercent ~= nil then parts[#parts + 1] = "Price " .. tostring(rule.pricePercent) .. "%" end
    if rule.mult ~= nil then
        parts[#parts + 1] = "Price " .. tostring(math.floor((rule.mult * 100) + 0.5)) .. "%"
    end
    if rule.add ~= nil and rule.add ~= 0 then
        parts[#parts + 1] = (rule.add > 0 and "+$" or "-$") .. tostring(math.abs(rule.add))
    end
    if rule.minPrice ~= nil then parts[#parts + 1] = "Min $" .. tostring(rule.minPrice) end
    if rule.stockPercent ~= nil then parts[#parts + 1] = "Stock " .. tostring(rule.stockPercent) .. "%" end
    if rule.stockMin ~= nil or rule.stockMax ~= nil then
        parts[#parts + 1] = "Stock " .. tostring(rule.stockMin or "?") .. "-" .. tostring(rule.stockMax or "?")
    end
    if type(rule.addTags) == "table" and #rule.addTags > 0 then
        parts[#parts + 1] = "+Tags(" .. tostring(#rule.addTags) .. ")"
    end
    if type(rule.removeTags) == "table" and #rule.removeTags > 0 then
        parts[#parts + 1] = "-Tags(" .. tostring(#rule.removeTags) .. ")"
    end
    return table.concat(parts, " | ")
end

local function formatGlobalDiff(key, value, getPresetProfile)
    local spec = GLOBAL_LABELS[key]
    if key == "economyPreset" then
        local profile = getPresetProfile(value)
        return profile.name .. string.format(
            "  (Prices %d%%, Stock %d%%, Rare %d%%, Wear %d%%)",
            profile.globalPricePercent,
            profile.globalStockPercent,
            profile.rareItemPremiumPercent,
            profile.usedConditionImpactPercent
        )
    end
    if not spec then return tostring(value) end
    if spec.unit == "%" then
        return tostring(value) .. "%  (default " .. tostring(spec.default) .. "%)"
    end
    return tostring(value) .. "  (default " .. tostring(spec.default) .. ")"
end

local function friendlyItemTitle(fullType)
    if type(getItemNameFromFullType) == "function" then
        local ok, name = pcall(getItemNameFromFullType, fullType)
        if ok and type(name) == "string" and name ~= "" and name ~= fullType then
            return name .. " (" .. tostring(fullType) .. ")"
        end
    end
    return tostring(fullType)
end

function Diff.buildSummary(clean, catalogItems, activeModSet, getPresetProfile)
    local rows = {}
    local counts = {
        global = 0, categories = 0, subcategories = 0, tags = 0,
        mods = 0, items = 0, blacklist = 0, whitelist = 0, dormant = 0,
    }

    for k, v in pairs(clean.global) do
        local spec = GLOBAL_LABELS[k]
        counts.global = counts.global + 1
        rows[#rows + 1] = {
            section = "global",
            sectionLabel = "Global",
            key = k,
            displayTitle = spec and spec.title or tostring(k),
            summary = formatGlobalDiff(k, v, getPresetProfile),
            dormant = false,
        }
    end
    for k, rule in pairs(clean.categories) do
        counts.categories = counts.categories + 1
        rows[#rows + 1] = {
            section = "categories",
            sectionLabel = "Category",
            key = k,
            displayTitle = "Category: " .. tostring(k),
            summary = formatModifierSummary(rule),
            dormant = false,
        }
    end
    for k, rule in pairs(clean.subcategories) do
        counts.subcategories = counts.subcategories + 1
        local pretty = string.gsub(tostring(k), "%.", " -> ", 1)
        rows[#rows + 1] = {
            section = "subcategories",
            sectionLabel = "Subcategory",
            key = k,
            displayTitle = "Subcategory: " .. pretty,
            summary = formatModifierSummary(rule),
            dormant = false,
        }
    end
    for k, rule in pairs(clean.tags) do
        counts.tags = counts.tags + 1
        rows[#rows + 1] = {
            section = "tags",
            sectionLabel = "Tag / Rarity",
            key = k,
            displayTitle = "Tag: " .. tostring(k),
            summary = formatModifierSummary(rule),
            dormant = false,
        }
    end
    for k, rule in pairs(clean.mods) do
        counts.mods = counts.mods + 1
        local isDormant = type(activeModSet) == "table"
            and k ~= "Vanilla" and k ~= "Base"
            and activeModSet[k] ~= true
        if isDormant then counts.dormant = counts.dormant + 1 end
        rows[#rows + 1] = {
            section = "mods",
            sectionLabel = "Mod",
            key = k,
            displayTitle = "Mod: " .. tostring(k),
            summary = formatModifierSummary(rule),
            dormant = isDormant,
        }
    end
    for k, rule in pairs(clean.items) do
        counts.items = counts.items + 1
        local isDormant = type(catalogItems) == "table" and catalogItems[k] == nil
        if isDormant then counts.dormant = counts.dormant + 1 end
        rows[#rows + 1] = {
            section = "items",
            sectionLabel = "Item Override",
            key = k,
            displayTitle = "Item: " .. friendlyItemTitle(k),
            summary = formatModifierSummary(rule),
            dormant = isDormant,
        }
    end
    for _, fullType in ipairs(clean.rules.blacklist) do
        counts.blacklist = counts.blacklist + 1
        local isDormant = type(catalogItems) == "table" and catalogItems[fullType] == nil
        if isDormant then counts.dormant = counts.dormant + 1 end
        rows[#rows + 1] = {
            section = "blacklist",
            sectionLabel = "Blacklist",
            key = fullType,
            displayTitle = "Blacklisted: " .. friendlyItemTitle(fullType),
            summary = "Hidden from traders and market catalog",
            dormant = isDormant,
        }
    end
    for _, pat in ipairs(clean.rules.blacklistPatterns) do
        counts.blacklist = counts.blacklist + 1
        rows[#rows + 1] = {
            section = "blacklistPatterns",
            sectionLabel = "Blacklist Pattern",
            key = pat,
            displayTitle = "Blacklist Pattern: " .. tostring(pat),
            summary = "Hides every matching item ID from market",
            dormant = false,
        }
    end
    for _, fullType in ipairs(clean.rules.whitelist) do
        counts.whitelist = counts.whitelist + 1
        local isDormant = type(catalogItems) == "table" and catalogItems[fullType] == nil
        if isDormant then counts.dormant = counts.dormant + 1 end
        rows[#rows + 1] = {
            section = "whitelist",
            sectionLabel = "Whitelist",
            key = fullType,
            displayTitle = "Whitelisted: " .. friendlyItemTitle(fullType),
            summary = "Force-allowed (overrides blacklist rules)",
            dormant = isDormant,
        }
    end
    for _, pat in ipairs(clean.rules.whitelistPatterns) do
        counts.whitelist = counts.whitelist + 1
        rows[#rows + 1] = {
            section = "whitelistPatterns",
            sectionLabel = "Whitelist Pattern",
            key = pat,
            displayTitle = "Whitelist Pattern: " .. tostring(pat),
            summary = "Force-allows matching item IDs",
            dormant = false,
        }
    end

    PC_Util.sort(rows, _sortDiffEntry)
    return rows, counts
end

return Diff
