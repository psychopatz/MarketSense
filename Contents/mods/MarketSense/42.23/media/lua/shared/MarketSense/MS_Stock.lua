require "MarketSense/MS_AutoTag"

MarketSense = MarketSense or {}
MarketSense.Stock = MarketSense.Stock or {}

local Stock  = MarketSense.Stock
local Core   = MarketSense.Core
local DB     = MarketSense.HeuristicsDB
local Config = MarketSense.ItemRuntimeConfig

local function cloneStock(stock)
    return {
        min = math.max(0, tonumber(stock and stock.min) or 0),
        max = math.max(0, tonumber(stock and stock.max) or 0),
    }
end

local function applyEntry(entry, state)
    if type(entry) ~= "table" then return end
    if type(entry.stock) == "table" then
        state.stock = cloneStock(entry.stock)
    end
    if entry.stockMultiplier ~= nil then
        state.multiplier = state.multiplier * math.max(0, tonumber(entry.stockMultiplier) or 1)
    end
    if entry.minRatio ~= nil then
        state.minRatio = math.max(0, tonumber(entry.minRatio) or state.minRatio)
    end
end

function Stock.baseMaxForWeight(weight)
    weight = tonumber(weight) or 0
    -- PZ Java stores item Weight as 32-bit float (e.g., 0.2f -> 0.20000000298).
    -- Apply a small epsilon so exact boundary weights like 0.05/0.2/0.5/1.5/5.0
    -- match identically between PZ Java runtime and Lua double offline harness.
    if weight <= 0.05001 then return Config.stock.ultralightMax end
    if weight <= 0.20001 then return Config.stock.lightMax end
    if weight <= 0.50001 then return Config.stock.smallMax end
    if weight <= 1.50001 then return Config.stock.mediumMax end
    if weight <= 5.00001 then return Config.stock.heavyMax end
    return Config.stock.massiveMax
end

function Stock.calculate(fullType, ctx, details, options)
    ctx = ctx or MarketSense.PropertyReader.buildContext(fullType)
    details = details or {}
    options = type(options) == "table" and options or nil

    local baseStock = details.stock and cloneStock(details.stock) or {
        min = 0,
        max = Stock.baseMaxForWeight(ctx.weight),
    }
    if baseStock.min <= 0 then
        baseStock.min = math.floor(baseStock.max * (Config.stock.defaultMinRatio or 0.2))
    end

    local tags = { details.primary }
    if details.rarity  then table.insert(tags, "Rarity."  .. details.rarity) end
    if details.craft   and details.craft   ~= "" then table.insert(tags, "Craft."   .. details.craft)   end
    if details.tier    and details.tier    ~= "" then table.insert(tags, "Tier."    .. details.tier)    end
    if details.theme   and details.theme   ~= "" then table.insert(tags, "Theme."   .. details.theme)   end
    if details.origin  and details.origin  ~= "" then table.insert(tags, "Origin."  .. details.origin)  end

    local globalMult = (options and options.ignoreGlobalMultiplier == true)
        and 1.0
        or (Config.stock.globalMultiplier or 1.0)
    local tagMult    = Config.getSandboxTagMultiplier and Config.getSandboxTagMultiplier("Stock", tags) or 1.0

    local state = {
        stock      = baseStock,
        multiplier = (globalMult or 1.0) * tagMult,
        minRatio   = Config.stock.defaultMinRatio or 0.2,
    }

    applyEntry(DB.getCategory(details.category), state)
    for _, tag in ipairs(details.expandedTags or details.tags or {}) do
        applyEntry(DB.getTag(tag), state)
    end
    applyEntry(DB.getModule(ctx.moduleName), state)

    local itemEntry = DB.getItem(ctx.fullType)
    if itemEntry and type(itemEntry.stock) == "table" then
        return cloneStock(itemEntry.stock)
    end
    applyEntry(itemEntry, state)

    local maxValue = math.max(0, Core.round((state.stock.max or 0) * state.multiplier))
    maxValue = math.min(maxValue, Config.stock.maxCap or 100)
    local minValue = state.stock.min or 0
    minValue = math.max(minValue, math.floor(maxValue * state.minRatio))
    minValue = math.min(minValue, maxValue)

    return { min = minValue, max = maxValue }
end

return Stock
