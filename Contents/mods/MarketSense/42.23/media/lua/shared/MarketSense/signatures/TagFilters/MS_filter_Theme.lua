-- MS_filter_Theme.lua
-- Axis 6 (12 lean multi-label tags): Active Game Mechanics Only.
-- Events/Domains: Theme.Combat, Theme.Medical, Theme.Survival, Theme.Power,
--                 Theme.Fuel, Theme.Communication, Theme.Toolcraft, Theme.Sanitation
-- Weather:        Theme.Winter, Theme.Rain
-- Quirks:         Theme.Smoking, Theme.Alcohol

local Rules = require "MarketSense/signatures/TagFilters/MS_filter_Theme_Rules"
local H = require "MarketSense/signatures/TagFilters/MS_filter_Theme_Helpers"

MarketSense = MarketSense or {}
MarketSense.Filters = MarketSense.Filters or {}
MarketSense.Filters.Theme = MarketSense.Filters.Theme or {}

local Filter = MarketSense.Filters.Theme

local function hasTag(tags, target)
    for i = 1, #(tags or {}) do
        if tags[i] == target then return true end
    end
    return false
end

local function addTheme(result, tags, tag, field, term, conf, extra)
    if not Rules.ALLOWED_THEMES[tag] then return end
    if hasTag(tags, tag) then return end
    tags[#tags + 1] = tag
    H.addEvidence(result, tag, field, term, conf or 0.85, extra)
end

-- apply(ctx, result) — mutates result.tags in-place, returns result.
function Filter.apply(ctx, result)
    result = result or {}
    local tags = result.tags or {}

    -- Strip any retired Theme.* tags if injected by legacy overrides
    local cleaned = {}
    for i = 1, #tags do
        local t = tostring(tags[i] or "")
        if string.sub(t, 1, 6) == "Theme." then
            if Rules.ALLOWED_THEMES[t] then
                cleaned[#cleaned + 1] = t
            end
        else
            cleaned[#cleaned + 1] = t
        end
    end
    tags = cleaned

    local cat = tostring(result.category or "Misc")
    local prim = tostring(result.primary or "")

    -- Category/structural domain themes
    if cat == "Weapon" or hasTag(tags, "Protection.Armored") or hasTag(tags, "Craft.Military") then
        addTheme(result, tags, "Theme.Combat", "category", cat, 0.90)
    end
    if cat == "Medical" then
        addTheme(result, tags, "Theme.Medical", "category", "Medical", 0.95)
    end
    if cat == "Tool" then
        addTheme(result, tags, "Theme.Toolcraft", "category", "Tool", 0.88)
    end
    if prim == "LiquidFuel" or prim == "LiquidGasoline" or string.find(prim, "Fuel", 1, true) ~= nil then
        addTheme(result, tags, "Theme.Fuel", "primary", prim, 0.95)
    end
    if prim == "LiquidAlcohol" or (ctx and (tonumber(ctx.alcoholPower) or 0) > 0 and cat ~= "Medical") then
        addTheme(result, tags, "Theme.Alcohol", "primary", prim, 0.92)
    end
    if ctx and ctx.deviceData ~= nil then
        addTheme(result, tags, "Theme.Communication", "deviceData", "device", 0.94)
        addTheme(result, tags, "Theme.Power", "deviceData", "device", 0.88)
    end

    -- Text/evidence rules for the 12 lean themes
    local idLower = tostring(ctx and ctx.idLower or "")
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
        elseif matched and rule.tag == "Theme.Combat" and term == "magazine" and cat == "Literature" then
            matched = false
        elseif matched and rule.tag == "Theme.Medical" and term == "splint" and cat == "Resource" then
            matched = false
        elseif matched and rule.tag == "Theme.Alcohol" and term == "scotch"
            and string.find(idLower, "tape", 1, true) ~= nil
        then
            matched = false
        elseif matched and rule.tag == "Theme.Toolcraft" and cat == "Clothing"
            and term ~= "welding" and term ~= "blacksmith"
        then
            matched = false
        end
        if matched then
            addTheme(result, tags, rule.tag, field, term, 0.85)
        end
    end

    -- Weather themes: Theme.Winter & Theme.Rain (numeric protection + text cues)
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
    local winterField, winterTerm = H.findTerm(ctx, Rules.WINTER_TERMS, Rules.TEXT_FIELDS)
    if clothingContext and (winterByInsulation or winterByWind) then
        addTheme(result, tags, "Theme.Winter",
            winterByInsulation and "insulation" or "windResistance",
            ">= " .. tostring(winterByInsulation and winterInsulationThreshold or winterWindThreshold),
            0.92)
    elseif clothingContext and winterField ~= nil then
        addTheme(result, tags, "Theme.Winter", winterField, winterTerm, 0.88)
    end

    local rainField, rainTerm = H.findTerm(ctx, Rules.RAIN_TERMS, Rules.TEXT_FIELDS)
    local rainThreshold = H.configuredPricingValue(
        "PriceThemeRainMinWaterResistance", "clothingPricing",
        "rainMinWaterResistance", 0.50)
    local rainNumeric = clothingContext and waterResistance ~= nil and waterResistance >= rainThreshold
    if rainField ~= nil or rainNumeric then
        addTheme(result, tags, "Theme.Rain",
            rainField ~= nil and rainField or "waterResistance",
            rainField ~= nil and rainTerm or (">= " .. tostring(rainThreshold)),
            0.92)
    end

    result.tags = tags
    return result
end

return Filter
