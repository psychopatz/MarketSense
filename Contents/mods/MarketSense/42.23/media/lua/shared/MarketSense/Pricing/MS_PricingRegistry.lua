-- Self-registering category pricing registry for MarketSense.
-- Allows built-in pricing modules and third-party expansions to register or
-- extend category pricers without editing MS_PricingRaw.lua.
-- Hot-path lookup is O(1) with zero per-item allocations; third-party handlers
-- are fault-isolated via PC_Util.safeBoundary.

local PC_Registry = require "PsychopatzCore/Collections/PC_Registry"
local PC_Util = require "PsychopatzCore/Collections/PC_Util"

MarketSense = MarketSense or {}
MarketSense.Pricing = MarketSense.Pricing or {}

local Pricing = MarketSense.Pricing

local function validatePricer(entry)
    if type(entry.calculate) ~= "function" then
        return false, "calculate_must_be_function"
    end
    return true
end

local REG = PC_Registry.GetOrCreate("MarketSense.Pricing", {
    onDuplicate = "replace",
    orderBy = "id_asc",
    validate = validatePricer,
})

Pricing.CategoryRegistry = REG

function Pricing.RegisterCategory(categoryOrList, spec, opts)
    opts = type(opts) == "table" and opts or {}
    if type(spec) == "function" then
        spec = { calculate = spec }
    end
    if type(spec) ~= "table" then
        return false, "spec_must_be_table_or_function"
    end
    if type(categoryOrList) == "table" then
        local allOk = true
        for i = 1, #categoryOrList do
            local ok = REG:Register(categoryOrList[i], PC_Util.shallowCopy(spec), opts)
            if not ok then allOk = false end
        end
        return allOk
    end
    return REG:Register(categoryOrList, spec, opts)
end

function Pricing.ExtendCategory(category, patch, opts)
    return REG:Extend(category, patch, opts)
end

function Pricing.GetCategoryHandler(category)
    return REG:Get(category)
end

function Pricing.EvaluateCategory(category, ctx, details, base, fallbackScore)
    local entry = REG:Get(category)
    if not entry then
        return fallbackScore, nil
    end
    if entry._owner == "MarketSense" then
        return entry.calculate(ctx, details, base)
    end
    local ok, score, heuristic = REG:CallSafe(category, "calculate", ctx, details, base)
    if ok and tonumber(score) ~= nil then
        return tonumber(score), heuristic
    end
    return fallbackScore, nil
end

return Pricing
