-- MarketSense YieldResolver facade and recipe-yield resolution API.
require "MarketSense/MS_Core"
local H = require "MarketSense/Pricing/MS_YieldResolver_Helpers"
local Index = require "MarketSense/Pricing/MS_YieldResolver_Index"

MarketSense = MarketSense or {}
MarketSense.YieldResolver = MarketSense.YieldResolver or {}

local Resolver = MarketSense.YieldResolver
local Core = MarketSense.Core

Resolver.VERSION = 2
Resolver.state = Resolver.state or {
    version = Resolver.VERSION,
    built = false,
    bySource = {},
    negativeCache = {},
    recipeCount = 0,
    sourceCount = 0,
    external = nil,
}

-- A PZ Lua reload can preserve MarketSense while replacing this module.
if Resolver.state.version ~= Resolver.VERSION then
    Resolver.state.version = Resolver.VERSION
    Resolver.state.built = false
    Resolver.state.bySource = {}
    Resolver.state.negativeCache = {}
    Resolver.state.recipeCount = 0
    Resolver.state.sourceCount = 0
    Resolver.state.external = nil
end

local function looksLikePackagedSource(fullType)
    local lowered = H.lower(fullType)
    return string.find(lowered, "box", 1, true) ~= nil
        or string.find(lowered, "carton", 1, true) ~= nil
        or string.find(lowered, "pack", 1, true) ~= nil
        or string.find(lowered, "bundle", 1, true) ~= nil
        or string.find(lowered, "case", 1, true) ~= nil
end

local function discoverSourceRecords(fullType, ctx)
    local manager = H.recipeManager()
    if manager == nil then return {} end

    local records = {}
    local names = {}
    if ctx and ctx.doubleClickRecipe then
        names[#names + 1] = ctx.doubleClickRecipe
    end
    if ctx and ctx.openingRecipe then
        names[#names + 1] = ctx.openingRecipe
    end
    local seenRecipes = {}
    for _, name in ipairs(names) do
        name = H.trim(name)
        if name ~= "" and not seenRecipes[H.lower(name)] then
            seenRecipes[H.lower(name)] = true
            local recipe = H.callValue(manager, "getCraftRecipe", name)
            if recipe then
                local record = Index.buildRecordForSource(recipe, fullType)
                if record then records[#records + 1] = record end
            end
        end
    end

    if #records > 0 or not looksLikePackagedSource(fullType) then
        return records
    end

    -- Fall back to full scan only if initial global index was empty.
    if (tonumber(Resolver.state.recipeCount) or 0) > 0 then
        return records
    end
    local recipes = H.callValue(manager, "getAllCraftRecipes")
    H.eachValue(recipes, function(recipe)
        local record = Index.buildRecordForSource(recipe, fullType)
        if record then records[#records + 1] = record end
    end)
    return records
end

local function pointerMatches(ctx, recipe)
    local name = H.lower(recipe)
    return name ~= "" and (
        H.lower(ctx.doubleClickRecipe or "") == name
        or H.lower(ctx.openingRecipe or "") == name
    )
end

local function copyCandidate(record, ctx)
    local candidate = Core.deepCopy(record)
    local explicit = pointerMatches(ctx, record.recipe)
    candidate.candidateMethod = explicit and "explicit_property"
        or (H.recipeLooksLikeYield(record.recipe) and "recipe_name" or "recipe_graph")
    candidate.explicit = explicit
    candidate.nameHeuristic = H.recipeLooksLikeYield(record.recipe)
    return candidate
end

local function externalRecords(fullType)
    local records = Resolver.state.external and Resolver.state.external[fullType]
    if records ~= nil then return records end
    if Resolver.state.external then
        for source, entries in pairs(Resolver.state.external) do
            if H.lower(source) == H.lower(fullType) then return entries end
        end
    end
    return nil
end

function Resolver.setRecipeIndex(index)
    Resolver.state.external = type(index) == "table" and index or {}
    Resolver.state.bySource = Resolver.state.external
    Resolver.state.negativeCache = {}
    local indexedRecords = 0
    for _, records in pairs(Resolver.state.external) do
        if type(records) == "table" then
            indexedRecords = indexedRecords + #records
        end
    end
    Resolver.state.recipeCount = indexedRecords
    Resolver.state.sourceCount = indexedRecords
    Resolver.state.built = true
end

function Resolver.clear()
    Resolver.state.built = false
    Resolver.state.bySource = {}
    Resolver.state.negativeCache = {}
    Resolver.state.recipeCount = 0
    Resolver.state.sourceCount = 0
    Resolver.state.external = nil
end

local function ensureIndex()
    if Resolver.state.built then return end
    local index, recipeCount, sourceCount = Index.buildRuntimeIndex()
    Resolver.state.bySource = index
    Resolver.state.negativeCache = {}
    Resolver.state.recipeCount = recipeCount
    Resolver.state.sourceCount = sourceCount
    Resolver.state.built = true
end

function Resolver.resolve(ctx, options)
    ctx = ctx or {}
    local fullType = H.trim(ctx.fullType)
    if fullType == "" then
        return {
            status = "not_detected",
            resolution = "none",
            sourceFullType = fullType,
            candidates = {},
            candidateCount = 0,
            recipeCount = Resolver.state.recipeCount,
            sourceCount = Resolver.state.sourceCount,
        }
    end

    local allowColdIndex = not (type(options) == "table" and options.allowColdIndex == false)
    local records
    if allowColdIndex then
        ensureIndex()
        records = externalRecords(fullType) or Resolver.state.bySource[fullType] or {}
    elseif Resolver.state.built then
        records = externalRecords(fullType) or Resolver.state.bySource[fullType] or {}
    else
        -- Fast O(1) path for live ticks when global recipe index is not built.
        records = externalRecords(fullType) or {}
        if #records == 0 and Resolver.state.external == nil then
            local manager = H.recipeManager()
            if manager ~= nil then
                local names = {}
                if ctx.doubleClickRecipe and ctx.doubleClickRecipe ~= "" then
                    names[#names + 1] = ctx.doubleClickRecipe
                end
                if ctx.openingRecipe and ctx.openingRecipe ~= "" then
                    names[#names + 1] = ctx.openingRecipe
                end
                for i = 1, #names do
                    local recipe = H.callValue(manager, "getCraftRecipe", H.trim(names[i]))
                    if recipe then
                        local rec = Index.buildRecordForSource(recipe, fullType)
                        if rec then records[#records + 1] = rec end
                    end
                end
            end
        end
    end
    local hasExplicitHint = (ctx.doubleClickRecipe ~= nil and ctx.doubleClickRecipe ~= "")
        or (ctx.openingRecipe ~= nil and ctx.openingRecipe ~= "")
    if allowColdIndex and #records == 0 and Resolver.state.external == nil
        and (hasExplicitHint or not (Resolver.state.negativeCache and Resolver.state.negativeCache[fullType]))
    then
        records = discoverSourceRecords(fullType, ctx)
        if #records > 0 then
            Resolver.state.bySource[fullType] = records
            Resolver.state.sourceCount = Resolver.state.sourceCount + 1
        elseif (tonumber(Resolver.state.recipeCount) or 0) > 0 and not hasExplicitHint then
            Resolver.state.negativeCache = Resolver.state.negativeCache or {}
            Resolver.state.negativeCache[fullType] = true
        end
    end
    local candidates = {}
    for _, record in ipairs(records) do
        local inputAmount = tonumber(record.inputAmount) or 1.0
        local inputMaxAmount = tonumber(record.inputMaxAmount) or inputAmount
        local inputCount = tonumber(record.inputCount) or H.MAX_RECIPE_INPUTS
        local inputVariable = record.inputVariable == true
        local explicit = pointerMatches(ctx, record.recipe)
        local named = record.nameHeuristic == true or H.recipeLooksLikeYield(record.recipe)
        if inputCount <= H.MAX_RECIPE_INPUTS and inputAmount >= 1.0
            and inputMaxAmount <= 1.0 and not inputVariable
            and (explicit or named) then
            candidates[#candidates + 1] = copyCandidate(record, ctx)
        end
    end

    if #candidates == 0 then
        return {
            status = "not_detected",
            resolution = "none",
            sourceFullType = fullType,
            candidates = {},
            candidateCount = 0,
            recipeCount = Resolver.state.recipeCount,
            sourceCount = Resolver.state.sourceCount,
        }
    end

    local explicitCandidates = {}
    for _, candidate in ipairs(candidates) do
        if candidate.explicit then explicitCandidates[#explicitCandidates + 1] = candidate end
    end
    local selected = #explicitCandidates > 0 and explicitCandidates or candidates
    local chosen = #selected == 1 and selected[1] or nil
    local status = "ambiguous"
    local resolution = "ambiguous"
    local outputs = {}
    if chosen then
        resolution = chosen.resolution or "unresolved"
        status = resolution == "exact" and "resolved" or resolution
        if status == "resolved" then outputs = H.copyOutputs(chosen.outputs) end
    end

    return {
        status = status,
        resolution = resolution,
        sourceFullType = fullType,
        recipe = chosen and chosen.recipe or nil,
        source = chosen and chosen.source or nil,
        candidateMethod = chosen and chosen.candidateMethod or nil,
        explicit = chosen and chosen.explicit == true or false,
        nameHeuristic = chosen and chosen.nameHeuristic == true or false,
        outputs = outputs,
        candidates = candidates,
        candidateCount = #candidates,
        recipeCount = Resolver.state.recipeCount,
        sourceCount = Resolver.state.sourceCount,
    }
end

function Resolver.getStats()
    ensureIndex()
    return {
        version = Resolver.VERSION,
        recipeCount = Resolver.state.recipeCount,
        sourceCount = Resolver.state.sourceCount,
        external = Resolver.state.external ~= nil,
    }
end

return Resolver
