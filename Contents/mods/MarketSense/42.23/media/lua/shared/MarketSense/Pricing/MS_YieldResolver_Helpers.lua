-- MarketSense YieldResolver shared collection, script-flag, and recipe helpers.
require "MarketSense/MS_Core"

local Core = MarketSense.Core
local H = {}

H.MAX_RECIPE_INPUTS = 1
H.RESOLUTION_PRIORITY = {
    exact = 0,
    probabilistic = 1,
    ambiguous = 2,
    unresolved = 3,
}
H.PACKAGING_NAME_MARKERS = {
    "open", "unpack", "unbundle", "unstack", "unbox",
    "slice", "halve", "split", "separate", "smash",
}

function H.trim(value)
    return Core.trim and Core.trim(value) or tostring(value or "")
end

function H.lower(value)
    return string.lower(tostring(value or ""))
end

function H.callValue(object, methodName, ...)
    if object == nil or type(methodName) ~= "string" then return nil end
    local method = object[methodName]
    if type(method) ~= "function" then return nil end
    return method(object, ...)
end

function H.eachValue(collection, callback)
    if collection == nil or type(callback) ~= "function" then return end
    Core.forEachCollection(collection, callback)
end

function H.listValues(collection)
    local result = {}
    H.eachValue(collection, function(value)
        result[#result + 1] = value
    end)
    return result
end

function H.fullTypeOf(item)
    if item == nil then return "" end
    local fullType = H.trim(H.callValue(item, "getFullName"))
    if fullType ~= "" then return fullType end

    local moduleName = H.trim(H.callValue(item, "getModuleName"))
    local typeName = H.trim(H.callValue(item, "getName"))
    if moduleName ~= "" and typeName ~= "" then
        return moduleName .. "." .. typeName
    end
    return ""
end

function H.scriptFlags(script)
    local original = H.trim(H.callValue(script, "getOriginalLine"))
    local flags = {}
    local flagBlock = string.match(original, "flags%s*%[([^%]]+)%]")
    if flagBlock == nil then return flags end
    for flag in string.gmatch(flagBlock, "[^;,%s]+") do
        flags[#flags + 1] = flag
    end
    return flags
end

function H.hasFlag(flags, wanted)
    wanted = H.lower(wanted)
    for _, flag in ipairs(flags or {}) do
        if H.lower(flag) == wanted then return true end
    end
    return false
end

function H.addUnique(list, value)
    value = H.trim(value)
    if value == "" then return end
    for _, existing in ipairs(list) do
        if existing == value then return end
    end
    list[#list + 1] = value
end

function H.mergeResolution(current, candidate)
    local currentPriority = H.RESOLUTION_PRIORITY[current] or 0
    local candidatePriority = H.RESOLUTION_PRIORITY[candidate] or 3
    return candidatePriority > currentPriority and candidate or current
end

function H.copyOutputs(outputs)
    local result = {}
    for _, output in ipairs(outputs or {}) do
        result[#result + 1] = {
            fullType = output.fullType,
            quantity = output.quantity,
            chance = output.chance,
            inputFlags = Core.deepCopy(output.inputFlags or {}),
            outputFlags = Core.deepCopy(output.outputFlags or {}),
            possibleOutputs = Core.deepCopy(output.possibleOutputs or {}),
            maxQuantity = output.maxQuantity,
            resolution = output.resolution,
            inheritFoodAge = output.inheritFoodAge == true,
        }
    end
    return result
end

function H.recipeName(recipe)
    return H.trim(H.callValue(recipe, "getName"))
end

function H.recipeLooksLikeYield(name)
    local lowered = H.lower(name)
    for _, marker in ipairs(H.PACKAGING_NAME_MARKERS) do
        if string.find(lowered, marker, 1, true) then
            return true
        end
    end
    return false
end

function H.collectionContainsFullType(collection, wanted)
    wanted = H.lower(wanted)
    local found = false
    H.eachValue(collection, function(item)
        if H.lower(H.fullTypeOf(item)) == wanted then found = true end
    end)
    return found
end

function H.recipeManager()
    local manager = nil
    if type(getScriptManager) == "function" then
        manager = getScriptManager()
    end
    if manager == nil and ScriptManager and ScriptManager.instance then
        manager = ScriptManager.instance
    end
    return manager
end

return H
