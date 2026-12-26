-- MarketSense ItemAvailability script, recipe, and runtime-table scanners.
require "MarketSense/MS_Core"
local Records = require "MarketSense/MS_ItemAvailability_Records"

local Core = MarketSense.Core
local Scanners = {}

local RUNTIME_SOURCES = {
    -- PZ 42.23 keeps direct room/container entries in Distributions and the
    -- procedural tables below it.  Keep both: some valid items are only
    -- present in one of these layers.
    { name = "Distributions", channel = "loot" },
    { name = "ProceduralDistributions", channel = "loot" },
    { name = "SuburbsDistributions", channel = "loot" },
    { name = "VehicleDistributions", channel = "loot" },
    { name = "ForageSystem", channel = "forage" },
    { name = "forageSystem", channel = "forage" },
    { name = "farming_vegetableconf", channel = "farming" },
    { name = "Fishing", channel = "fishing" },
    { name = "TrapAnimals", channel = "trapping" },
    { name = "AnimalPartsDefinitions", channel = "animal" },
    { name = "AnimalDefinitions", channel = "animal" },
}

local function eachValue(collection, callback)
    if collection == nil or type(callback) ~= "function" then return end
    Core.forEachCollection(collection, callback)
end

local function looksInternal(item, fullType)
    local name = Records.lower(fullType)
    local displayCategory = Records.lower(Records.callValue(item, "getDisplayCategory"))
    local displayName = Records.lower(Records.callValue(item, "getDisplayName"))
    local tooltip = Records.lower(Records.callValue(item, "getTooltip"))

    if Records.callBoolean(item, "getObsolete") == true then
        return "engine:obsolete"
    end
    if Records.callBoolean(item, "isHidden") == true then
        return "engine:hidden"
    end
    if displayCategory == "hidden" or displayCategory == "debug"
        or displayCategory == "internal" or displayCategory == "zeddmg" then
        return "display category: " .. displayCategory
    end
    if string.find(name, "zeddmg_", 1, true)
        or string.find(name, ".wound_", 1, true)
        or string.find(name, ".bandage_", 1, true)
        or string.find(name, "debug", 1, true)
        or string.find(name, "dummy", 1, true)
        or string.find(name, "placeholder", 1, true) then
        return "internal/debug item name"
    end
    if string.find(displayName, "dummy item", 1, true)
        or string.find(displayName, "do not spawn", 1, true)
        or string.find(displayName, "do not use", 1, true)
        or string.find(tooltip, "dummy item", 1, true)
        or string.find(tooltip, "do not spawn", 1, true)
        or string.find(tooltip, "do not use", 1, true) then
        return "tooltip explicitly marks item as non-spawnable"
    end

    return nil
end

local SCRIPT_SIGNALS = {
    { method = "canSpawnAsLoot", channel = "loot", label = "Item.canSpawnAsLoot" },
    { method = "isCraftRecipeProduct", channel = "craft", label = "Item.isCraftRecipeProduct" },
    { method = "canBeForaged", channel = "forage", label = "Item.canBeForaged" },
}

function Scanners.inspectScriptItem(state, item)
    local fullType = Records.fullTypeOf(item)
    if fullType == "" then return end

    local exclusion = looksInternal(item, fullType)
    if exclusion then
        Records.addExclusion(state, fullType, exclusion)
    end

    for _, signal in ipairs(SCRIPT_SIGNALS) do
        local value = Records.callBoolean(item, signal.method)
        if value ~= nil then
            state.engineSignals[signal.method] = true
            if value then
                Records.addChannel(state, fullType, signal.channel, "engine:" .. signal.label)
                Records.addEngineSignal(state, fullType, signal.label)
            end
        end
    end
end

function Scanners.scanRegularRecipe(state, recipe, index)
    local result = Records.callValue(recipe, "getResult")
    local item = result and Records.resolveItem(state, Records.callValue(result, "getFullType")) or nil
    if not item and result then
        local resultType = Records.trim(Records.callValue(result, "getType"))
        item = Records.resolveItem(state, resultType)
    end
    if item then
        Records.addChannel(state, Records.fullTypeOf(item), "craft", "regular recipe #" .. tostring(index))
    end
end

function Scanners.scanCraftRecipe(state, recipe, recipeIndex)
    local outputs = Records.callValue(recipe, "getOutputs")
    eachValue(outputs, function(output, outputIndex)
        local resultItems = Records.callValue(output, "getPossibleResultItems")
        eachValue(resultItems, function(item)
            local fullType = Records.fullTypeOf(item)
            if fullType ~= "" then
                Records.addChannel(state, fullType, "craft", "craft recipe #" .. tostring(recipeIndex)
                    .. ".output#" .. tostring(outputIndex))
            end
        end)
    end)
end

function Scanners.scanEvolvedRecipe(state, recipe, index)
    local fullType = Records.trim(Records.callValue(recipe, "getFullResultItem"))
    local item = Records.resolveItem(state, fullType)
    if not item then
        item = Records.resolveItem(state, Records.callValue(recipe, "getResultItem"))
    end
    if item then
        Records.addChannel(state, Records.fullTypeOf(item), "evolved_recipe", "evolved recipe #" .. tostring(index))
    end
end

-- Recipe collections can contain thousands of Java objects; keep a cursor per
-- phase so scheduled rebuilds use the same item/time budget as item discovery.
function Scanners.stepRecipeCollection(job, state, stateName, collection, scanItem,
    startedAt, maxMs, maxItems)
    local cursor = job[stateName]
    if cursor == nil then
        cursor = {
            collection = collection,
            index = 0,
            total = Records.collectionSize(collection),
        }
        job[stateName] = cursor
    end

    local processed = 0
    while cursor.index < cursor.total
        and not Records.budgetReached(startedAt, maxMs, processed, maxItems)
    do
        local index = cursor.index
        local recipe = Records.collectionValue(cursor.collection, index)
        cursor.index = index + 1
        processed = processed + 1
        if recipe ~= nil then
            scanItem(state, recipe, index + 1)
        end
    end

    return cursor.index >= cursor.total
end

local function makeRuntimeFrame(value, channel, source, path, depth, seen)
    if type(value) ~= "table" or depth > 10 then return nil end
    seen = seen or {}
    if seen[value] then return nil end
    seen[value] = true

    local keys = {}
    for key in pairs(value) do
        keys[#keys + 1] = key
    end
    return {
        kind = "table",
        value = value,
        channel = channel,
        source = source,
        path = path,
        depth = depth,
        keys = keys,
        index = 1,
        seen = seen,
    }
end

local function makeLootFrame(value, source, path)
    if type(value) ~= "table" then return nil end
    local length = #value
    if length < 2 then return nil end

    local totalWeight = 0
    for index = 1, length, 2 do
        local weight = tonumber(value[index + 1])
        if weight ~= nil then totalWeight = totalWeight + math.max(0, weight) end
    end

    return {
        kind = "loot",
        value = value,
        source = source,
        path = path,
        length = length,
        totalWeight = totalWeight,
        index = 1,
    }
end

-- Runtime tables are arbitrary nested Lua structures; scheduled rebuilds use
-- explicit frames so one source can yield between table keys.
-- Table-key hops are ~100x cheaper than full ScriptItem evaluations, so scale
-- the per-tick step cap while keeping the strict `maxMs` frame time budget.
function Scanners.stepRuntimeSources(job, state, maxItems, maxMs, startedAt)
    job.runtimeStack = job.runtimeStack or {}
    job.runtimeSourceIndex = job.runtimeSourceIndex or 1
    local processed = 0
    local rawMax = tonumber(maxItems) or 24
    local maxSteps = rawMax <= 4 and rawMax or math.max(512, rawMax * 24)

    while not Records.budgetReached(startedAt, maxMs, processed, maxSteps) do
        local stack = job.runtimeStack
        local frame = stack[#stack]
        if frame == nil then
            local source = RUNTIME_SOURCES[job.runtimeSourceIndex]
            if source == nil then return true end

            job.runtimeSourceIndex = job.runtimeSourceIndex + 1
            local value = _G[source.name]
            if type(value) == "table" then
                state.sourceCount = state.sourceCount + 1
                local root = makeRuntimeFrame(value, source.channel, source.name,
                    source.name, 0, {})
                if root then stack[#stack + 1] = root end
            end
        elseif frame.kind == "loot" then
            if frame.index > frame.length then
                stack[#stack] = nil
            else
                local index = frame.index
                local itemName = frame.value[index]
                local weight = tonumber(frame.value[index + 1])
                frame.index = index + 2
                processed = processed + 1
                if type(itemName) == "string" then
                    local item = Records.resolveItem(state, itemName)
                    if item then
                        weight = weight and math.max(0, weight) or nil
                        local relativeWeight
                        if frame.totalWeight > 0 and weight ~= nil then
                            relativeWeight = weight / frame.totalWeight
                        end
                        local fullType = Records.fullTypeOf(item)
                        local lootSource = tostring(frame.source) .. ":"
                            .. tostring(frame.path or "items")
                        Records.addLootEvidence(state, fullType, lootSource,
                            "runtime:" .. tostring(frame.source) .. ":"
                                .. tostring(frame.path or "items"),
                            weight, relativeWeight)
                    end
                end
            end
        elseif frame.index > #frame.keys then
            stack[#stack] = nil
        else
            local key = frame.keys[frame.index]
            frame.index = frame.index + 1
            processed = processed + 1
            local child = frame.value[key]
            local keyText = tostring(key or "")
            if frame.channel == "loot" and keyText == "items"
                and type(child) == "table"
            then
                local loot = makeLootFrame(child, frame.source,
                    frame.path and (frame.path .. ".items") or "items")
                if loot then stack[#stack + 1] = loot end
            elseif type(child) == "string" then
                local item = Records.resolveItem(state, child)
                if item then
                    Records.addChannel(state, Records.fullTypeOf(item), frame.channel,
                        "runtime:" .. frame.source)
                end
            elseif type(child) == "table" then
                local childPath = frame.path
                    and (frame.path .. "." .. keyText) or keyText
                local childFrame = makeRuntimeFrame(child, frame.channel,
                    frame.source, childPath, frame.depth + 1, frame.seen)
                if childFrame then stack[#stack + 1] = childFrame end
            end
        end
    end

    return false
end

return Scanners
