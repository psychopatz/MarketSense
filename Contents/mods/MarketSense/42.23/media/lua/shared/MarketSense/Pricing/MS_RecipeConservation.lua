-- MS_RecipeConservation.lua
-- Stage 3: 2-Pass Build-Time Recipe-Graph Conservation.
-- Enforces:
--   1. Bundle <-> Unit conservation: Price(Bundle) = round(Price(Unit) * Yield * 0.88)
--   2. Craft.Improvised craft-input soft cap: Price(Output) <= MinInputCost * (1.25 + 0.15 * ReqSkill) + 12
--   3. Craft.Forged / high-skill craft floor: Price(Output) >= MinInputCost * (1.15 + 0.08 * ReqSkill)
--   4. Disassembly salvage floor: Price(Item) >= 0.90 * DisassemblySalvageValue
--   + emits diagnosticFlags.craft_exploit on any residual anomaly.

MarketSense = MarketSense or {}
MarketSense.RecipeConservation = MarketSense.RecipeConservation or {}

local Conservation = MarketSense.RecipeConservation

Conservation.BUNDLE_BULK_DISCOUNT = 0.88
Conservation.SALVAGE_FLOOR_RATIO = 0.90

local function hasTag(tags, target)
    for i = 1, #(tags or {}) do
        if tags[i] == target then return true end
    end
    return false
end

local function roundInt(val)
    return math.max(1, math.floor((tonumber(val) or 1) + 0.5))
end

-- Conserves a single item's price given optional craft/bundle/salvage bounds.
function Conservation.applySingle(price, entry, bounds)
    local working = tonumber(price) or 1
    if type(bounds) ~= "table" then return working, nil end
    local tags = entry and entry.tags or {}
    local info = {}

    -- 1. Bundle <-> Unit conservation (bulk discount 0.88x)
    local unitPrice = tonumber(bounds.unitPrice)
    local bundleYield = tonumber(bounds.bundleYield)
    if unitPrice and unitPrice > 0 and bundleYield and bundleYield > 1 then
        local conserved = roundInt(unitPrice * bundleYield * Conservation.BUNDLE_BULK_DISCOUNT)
        -- Ensure bundle is strictly more expensive than 1 single unit
        if conserved <= unitPrice then
            conserved = roundInt(unitPrice + math.max(1, math.floor(unitPrice * 0.25)))
        end
        working = conserved
        info.bundleConserved = true
        info.unitPrice = unitPrice
        info.bundleYield = bundleYield
    end

    -- 2. Craft.Improvised soft cap
    local minInputCost = tonumber(bounds.minInputCost)
    local reqSkill = math.max(0, tonumber(bounds.reqSkill) or 0)
    if minInputCost and minInputCost > 0 then
        info.craftInputCost = minInputCost
        if hasTag(tags, "Craft.Improvised") then
            local cap = minInputCost * (1.25 + 0.15 * reqSkill) + 12.0
            if working > cap then
                working = roundInt(cap)
                info.improvisedCapped = true
                info.improvisedCap = cap
            end
        elseif hasTag(tags, "Craft.Forged") or reqSkill >= 4 then
            -- 3. Skilled / Forged craft floor
            local floorVal = minInputCost * (1.15 + 0.08 * reqSkill)
            if working < floorVal then
                working = roundInt(floorVal)
                info.skilledFloored = true
                info.skilledFloor = floorVal
            end
        end
    end

    -- 4. Disassembly salvage floor
    local salvage = tonumber(bounds.disassemblySalvage)
    if salvage and salvage > 0 then
        local salvageFloor = salvage * Conservation.SALVAGE_FLOOR_RATIO
        if working < salvageFloor then
            working = roundInt(salvageFloor)
            info.salvageFloored = true
            info.salvageFloor = salvageFloor
        end
    end

    -- Residual craft exploit check
    if minInputCost and minInputCost > 0 and hasTag(tags, "Craft.Improvised") then
        local hardLimit = minInputCost * (1.35 + 0.15 * reqSkill) + 16.0
        if working > hardLimit then
            info.craftExploit = true
        end
    end

    return working, info
end

return Conservation
