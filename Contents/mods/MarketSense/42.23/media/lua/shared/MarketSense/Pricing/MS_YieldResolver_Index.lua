-- MarketSense YieldResolver recipe record construction and global craft-recipe index.
require "MarketSense/MS_Core"
local H = require "MarketSense/Pricing/MS_YieldResolver_Helpers"

local Core = MarketSense.Core
local Index = {}

local function resultPatternMatchesSource(mapper, resultItem, sourceFullType)
    if mapper == nil then return false, false end
    local pattern = H.callValue(mapper, "getPatternForResult", resultItem)
    local patternItems = H.listValues(pattern)
    if #patternItems == 0 then
        return false, false
    end
    return H.collectionContainsFullType(patternItems, sourceFullType), true
end

local function resolveOutputForSource(output, sourceFullType)
    local possible = H.listValues(H.callValue(output, "getPossibleResultItems"))
    local possibleTypes = {}
    for _, item in ipairs(possible) do
        H.addUnique(possibleTypes, H.fullTypeOf(item))
    end

    local mapper = H.callValue(output, "getOutputMapper")
    local mappedTypes = {}
    local hadPatterns = false
    for _, item in ipairs(possible) do
        local matches, hasPattern = resultPatternMatchesSource(mapper, item, sourceFullType)
        hadPatterns = hadPatterns or hasPattern
        if matches then H.addUnique(mappedTypes, H.fullTypeOf(item)) end
    end

    local amount = tonumber(H.callValue(output, "getAmount")) or 0
    local maxAmount = tonumber(H.callValue(output, "getMaxAmount")) or amount
    local chance = tonumber(H.callValue(output, "getChance"))
    if chance == nil then chance = 1.0 end
    local base = {
        quantity = amount,
        maxQuantity = maxAmount,
        chance = chance,
        outputFlags = H.scriptFlags(output),
    }
    base.inheritFoodAge = H.hasFlag(base.outputFlags, "InheritFoodAge")

    if hadPatterns then
        if #mappedTypes == 1 then
            base.fullType = mappedTypes[1]
            base.resolution = maxAmount ~= amount and "unresolved"
                or chance < 1.0 and "probabilistic" or "exact"
            return base
        end
        base.possibleOutputs = possibleTypes
        base.resolution = #mappedTypes > 1 and "ambiguous" or "unresolved"
        return base
    end

    if #possibleTypes == 1 then
        base.fullType = possibleTypes[1]
        base.resolution = maxAmount ~= amount and "unresolved"
            or chance < 1.0 and "probabilistic" or "exact"
        return base
    end

    base.possibleOutputs = possibleTypes
    base.resolution = #possibleTypes > 1 and "ambiguous" or "unresolved"
    return base
end

local function buildRecipeRecord(recipe, sourceFullType, inputScript, outputs)
    local inputAmount = tonumber(H.callValue(inputScript, "getAmount", sourceFullType))
    if inputAmount == nil then inputAmount = tonumber(H.callValue(inputScript, "getAmount")) end
    if inputAmount == nil then inputAmount = 1.0 end
    local inputMaxAmount = tonumber(
        H.callValue(inputScript, "getMaxAmount", sourceFullType)
    )
    if inputMaxAmount == nil then
        inputMaxAmount = tonumber(H.callValue(inputScript, "getMaxAmount"))
    end
    if inputMaxAmount == nil then inputMaxAmount = inputAmount end
    local inputFlags = H.scriptFlags(inputScript)
    local inheritFoodAge = H.hasFlag(inputFlags, "InheritFoodAge")
    for _, output in ipairs(outputs) do
        output.inputFlags = Core.deepCopy(inputFlags)
        output.inheritFoodAge = output.inheritFoodAge == true or inheritFoodAge
    end

    local record = {
        recipe = H.recipeName(recipe),
        source = "runtime_craft_recipe",
        sourceFullType = sourceFullType,
        inputAmount = inputAmount,
        inputMaxAmount = inputMaxAmount,
        inputVariable = inputMaxAmount ~= inputAmount,
        inputCount = 1,
        outputs = outputs,
        candidateMethod = H.recipeLooksLikeYield(H.recipeName(recipe)) and "recipe_name" or "recipe_graph",
        resolution = "exact",
    }

    for _, output in ipairs(outputs) do
        local outputResolution = output.resolution
            or (output.fullType and "exact" or "unresolved")
        if outputResolution ~= "exact" then
            record.resolution = H.mergeResolution(record.resolution, outputResolution)
        elseif tonumber(output.maxQuantity) ~= nil
            and tonumber(output.quantity) ~= tonumber(output.maxQuantity) then
            record.resolution = "unresolved"
        elseif tonumber(output.quantity) == nil or tonumber(output.quantity) <= 0 then
            record.resolution = "unresolved"
        end
    end
    if #outputs == 0 then record.resolution = "unresolved" end
    return record
end

function Index.buildRecordForSource(recipe, sourceFullType)
    local inputs = H.listValues(H.callValue(recipe, "getInputs"))
    if #inputs ~= H.MAX_RECIPE_INPUTS then return nil end

    local inputScript = inputs[1]
    local inputItems = H.listValues(H.callValue(inputScript, "getPossibleInputItems"))
    if not H.collectionContainsFullType(inputItems, sourceFullType) then
        return nil
    end

    local outputScripts = H.listValues(H.callValue(recipe, "getOutputs"))
    local outputs = {}
    for _, outputScript in ipairs(outputScripts) do
        local output = resolveOutputForSource(outputScript, sourceFullType)
        if output.fullType ~= nil or output.resolution ~= "unresolved" then
            outputs[#outputs + 1] = output
        end
    end
    return buildRecipeRecord(recipe, sourceFullType, inputScript, outputs)
end

local function precomputeOutputSpec(outputScript)
    local possible = H.listValues(H.callValue(outputScript, "getPossibleResultItems"))
    local possibleTypes = {}
    for i = 1, #possible do
        H.addUnique(possibleTypes, H.fullTypeOf(possible[i]))
    end

    local mapper = H.callValue(outputScript, "getOutputMapper")
    local mappedBySourceLower = nil
    local hadPatterns = false
    if mapper ~= nil then
        for i = 1, #possible do
            local resItem = possible[i]
            local pattern = H.callValue(mapper, "getPatternForResult", resItem)
            local patternItems = H.listValues(pattern)
            if #patternItems > 0 then
                hadPatterns = true
                mappedBySourceLower = mappedBySourceLower or {}
                local resType = H.fullTypeOf(resItem)
                if resType ~= "" then
                    for j = 1, #patternItems do
                        local srcKey = H.lower(H.fullTypeOf(patternItems[j]))
                        if srcKey ~= "" then
                            local list = mappedBySourceLower[srcKey]
                            if not list then
                                list = {}
                                mappedBySourceLower[srcKey] = list
                            end
                            H.addUnique(list, resType)
                        end
                    end
                end
            end
        end
    end

    local amount = tonumber(H.callValue(outputScript, "getAmount")) or 0
    local maxAmount = tonumber(H.callValue(outputScript, "getMaxAmount")) or amount
    local chance = tonumber(H.callValue(outputScript, "getChance"))
    if chance == nil then chance = 1.0 end
    local outFlags = H.scriptFlags(outputScript)
    local inheritFoodAge = H.hasFlag(outFlags, "InheritFoodAge")

    local staticOutput = nil
    if not hadPatterns then
        staticOutput = {
            quantity = amount,
            maxQuantity = maxAmount,
            chance = chance,
            outputFlags = outFlags,
            inheritFoodAge = inheritFoodAge,
        }
        if #possibleTypes == 1 then
            staticOutput.fullType = possibleTypes[1]
            staticOutput.resolution = maxAmount ~= amount and "unresolved"
                or chance < 1.0 and "probabilistic" or "exact"
        else
            staticOutput.possibleOutputs = possibleTypes
            staticOutput.resolution = #possibleTypes > 1 and "ambiguous" or "unresolved"
        end
    end

    return {
        amount = amount,
        maxAmount = maxAmount,
        chance = chance,
        outputFlags = outFlags,
        inheritFoodAge = inheritFoodAge,
        possibleTypes = possibleTypes,
        hadPatterns = hadPatterns,
        mappedBySourceLower = mappedBySourceLower,
        staticOutput = staticOutput,
    }
end

local function buildIndexedOutputsForSource(outputSpecs, sourceFullType, inputFlags, inputInheritFoodAge)
    local outputs = {}
    local srcLower = nil
    for i = 1, #outputSpecs do
        local spec = outputSpecs[i]
        local out
        if not spec.hadPatterns then
            local s = spec.staticOutput
            if s.fullType ~= nil or s.resolution ~= "unresolved" then
                out = {
                    fullType = s.fullType,
                    possibleOutputs = s.possibleOutputs,
                    quantity = s.quantity,
                    maxQuantity = s.maxQuantity,
                    chance = s.chance,
                    outputFlags = s.outputFlags,
                    inputFlags = inputFlags,
                    resolution = s.resolution,
                    inheritFoodAge = s.inheritFoodAge or inputInheritFoodAge,
                }
            end
        else
            if srcLower == nil then srcLower = H.lower(sourceFullType) end
            local mapped = spec.mappedBySourceLower and spec.mappedBySourceLower[srcLower] or nil
            local mappedCount = mapped and #mapped or 0
            local resolution
            local resolvedType = nil
            local possibleOutputs = nil
            if mappedCount == 1 then
                resolvedType = mapped[1]
                resolution = spec.maxAmount ~= spec.amount and "unresolved"
                    or spec.chance < 1.0 and "probabilistic" or "exact"
            else
                possibleOutputs = spec.possibleTypes
                resolution = mappedCount > 1 and "ambiguous" or "unresolved"
            end
            if resolvedType ~= nil or resolution ~= "unresolved" then
                out = {
                    fullType = resolvedType,
                    possibleOutputs = possibleOutputs,
                    quantity = spec.amount,
                    maxQuantity = spec.maxAmount,
                    chance = spec.chance,
                    outputFlags = spec.outputFlags,
                    inputFlags = inputFlags,
                    resolution = resolution,
                    inheritFoodAge = spec.inheritFoodAge or inputInheritFoodAge,
                }
            end
        end
        if out ~= nil then
            outputs[#outputs + 1] = out
        end
    end
    return outputs
end

function Index.buildRuntimeIndex()
    local index = {}
    local manager = H.recipeManager()
    if manager == nil then return index, 0, 0 end

    local recipes = H.callValue(manager, "getAllCraftRecipes")
    local recipeCount = 0
    local sourceCount = 0
    H.eachValue(recipes, function(recipe)
        recipeCount = recipeCount + 1
        local inputs = H.listValues(H.callValue(recipe, "getInputs"))
        if #inputs ~= H.MAX_RECIPE_INPUTS then return end

        local inputScript = inputs[1]
        local inputItems = H.listValues(H.callValue(inputScript, "getPossibleInputItems"))
        if #inputItems == 0 then return end

        local rName = H.recipeName(recipe)
        local candidateMethod = H.recipeLooksLikeYield(rName) and "recipe_name" or "recipe_graph"
        local inputFlags = H.scriptFlags(inputScript)
        local inputInheritFoodAge = H.hasFlag(inputFlags, "InheritFoodAge")
        local inputLine = H.trim(H.callValue(inputScript, "getOriginalLine"))
        local perItemAmounts = string.find(inputLine, ":", 1, true) ~= nil
        local baseInputAmount = tonumber(H.callValue(inputScript, "getAmount"))
        local baseInputMaxAmount = tonumber(H.callValue(inputScript, "getMaxAmount"))

        local outputScripts = H.listValues(H.callValue(recipe, "getOutputs"))
        local outputSpecs = {}
        for i = 1, #outputScripts do
            outputSpecs[i] = precomputeOutputSpec(outputScripts[i])
        end

        for i = 1, #inputItems do
            local sourceFullType = H.fullTypeOf(inputItems[i])
            if sourceFullType ~= "" then
                local inputAmount = perItemAmounts
                    and tonumber(H.callValue(inputScript, "getAmount", sourceFullType))
                    or nil
                if inputAmount == nil then inputAmount = baseInputAmount or 1.0 end
                local inputMaxAmount = perItemAmounts
                    and tonumber(H.callValue(inputScript, "getMaxAmount", sourceFullType))
                    or nil
                if inputMaxAmount == nil then inputMaxAmount = baseInputMaxAmount or inputAmount end

                local outputs = buildIndexedOutputsForSource(
                    outputSpecs, sourceFullType, inputFlags, inputInheritFoodAge
                )
                local resolution = #outputs == 0 and "unresolved" or "exact"
                for j = 1, #outputs do
                    local o = outputs[j]
                    local oRes = o.resolution or (o.fullType and "exact" or "unresolved")
                    if oRes ~= "exact" then
                        resolution = H.mergeResolution(resolution, oRes)
                    elseif tonumber(o.maxQuantity) ~= nil
                        and tonumber(o.quantity) ~= tonumber(o.maxQuantity)
                    then
                        resolution = "unresolved"
                    elseif tonumber(o.quantity) == nil or tonumber(o.quantity) <= 0 then
                        resolution = "unresolved"
                    end
                end
                local record = {
                    recipe = rName,
                    source = "runtime_craft_recipe",
                    sourceFullType = sourceFullType,
                    inputAmount = inputAmount,
                    inputMaxAmount = inputMaxAmount,
                    inputVariable = inputMaxAmount ~= inputAmount,
                    inputCount = 1,
                    outputs = outputs,
                    candidateMethod = candidateMethod,
                    resolution = resolution,
                }
                local bucket = index[sourceFullType]
                if not bucket then
                    bucket = {}
                    index[sourceFullType] = bucket
                end
                bucket[#bucket + 1] = record
                sourceCount = sourceCount + 1
            end
        end
    end)
    return index, recipeCount, sourceCount
end

return Index
