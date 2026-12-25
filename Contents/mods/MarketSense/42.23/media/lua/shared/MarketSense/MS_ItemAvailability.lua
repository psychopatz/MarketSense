-- MarketSense ItemAvailability facade and stepped rebuild orchestrator.
local PC_Util = require "PsychopatzCore/Collections/PC_Util"
require "MarketSense/MS_Core"
local Records = require "MarketSense/MS_ItemAvailability_Records"
local Scanners = require "MarketSense/MS_ItemAvailability_Scanners"

local function _sortAsc(left, right)
    return left < right
end

MarketSense = MarketSense or {}
MarketSense.ItemAvailability = MarketSense.ItemAvailability or {}

local Availability = MarketSense.ItemAvailability
local Core = MarketSense.Core

Availability.VERSION = 2
Availability.CHANNEL_LABELS = {
    loot = "loot/distribution",
    craft = "craft recipe output",
    evolved_recipe = "evolved recipe output",
    forage = "foraging",
    farming = "farming/harvest",
    fishing = "fishing catch",
    trapping = "trapping catch",
    animal = "animal/butchering output",
    scripted = "scripted game output",
}

Availability.state = Availability.state or {
    built = false,
    building = false,
    records = {},
    counts = {},
    itemCount = 0,
    sourceCount = 0,
    engineSignals = {},
    itemsByFullType = {},
    itemsByName = {},
}

function Availability.register(fullType, channel, reference)
    local item, resolved = Records.resolveItem(Availability.state, fullType)
    if item then
        Records.addChannel(Availability.state, resolved, channel, reference or "registered provider")
        return true
    end
    return false
end

local function resetState()
    Availability.state = {
        built = false,
        building = true,
        records = {},
        counts = {},
        itemCount = 0,
        sourceCount = 0,
        engineSignals = {},
        itemsByFullType = {},
        itemsByName = {},
    }
    return Availability.state
end

function Availability.beginRebuild(allItems)
    if allItems == nil and type(getAllItems) == "function" then
        allItems = getAllItems()
    end

    resetState()
    local job = {
        allItems = allItems,
        index = 0,
        total = Records.collectionSize(allItems),
        phase = "items",
        sourceIndex = 1,
        manager = nil,
        done = false,
    }
    Availability.state.rebuildJob = job
    return job
end

local function finishRebuild(job)
    local total = 0
    for _, record in pairs(Availability.state.records) do
        total = total + 1
        local status = #record.exclusions > 0 and "excluded"
            or Records.hasEntries(record.channels) and "obtainable" or "uncertain"
        Availability.state.counts[status] = (Availability.state.counts[status] or 0) + 1
    end
    Availability.state.itemCount = math.max(Availability.state.itemCount, total)
    Availability.state.built = true
    Availability.state.building = false
    Availability.state.rebuildJob = nil
    job.done = true
    job.phase = "done"
end

-- Advance the current phase by a bounded item/time budget so cold boot never
-- pays the complete acquisition scan in a single frame.
function Availability.stepRebuild(job, maxItems, maxMs)
    if type(job) ~= "table" or job.done then return true end
    maxItems = math.max(1, math.floor(tonumber(maxItems) or 1))
    maxMs = tonumber(maxMs)
    local startedAt = maxMs and Records.timestampMs() or nil
    local state = Availability.state

    if job.phase == "items" then
        local processed = 0
        while job.index < job.total and not Records.budgetReached(startedAt, maxMs, processed, maxItems) do
            local item = Records.collectionValue(job.allItems, job.index)
            job.index = job.index + 1
            processed = processed + 1
            if item ~= nil then
                state.itemCount = state.itemCount + 1
                local itemFullType = Records.fullTypeOf(item)
                if itemFullType ~= "" then
                    state.itemsByFullType[itemFullType] = item
                    local _, itemName = Core.splitFullType(itemFullType)
                    state.itemsByName[itemName] = state.itemsByName[itemName] or {}
                    state.itemsByName[itemName][#state.itemsByName[itemName] + 1] = item
                end
                Scanners.inspectScriptItem(state, item)
            end
        end
        if job.index < job.total then return false end
        job.phase = "regularRecipes"
        return false
    end

    if job.phase == "regularRecipes" then
        local manager = job.manager
        if manager == nil and type(getScriptManager) == "function" then
            manager = getScriptManager()
        end
        if manager == nil and ScriptManager and ScriptManager.instance then
            manager = ScriptManager.instance
        end
        job.manager = manager
        if manager then
            local recipes = job.regularRecipes
            if recipes == nil then
                recipes = Records.callValue(manager, "getAllRecipes")
                job.regularRecipes = recipes
            end
            if not Scanners.stepRecipeCollection(job, state, "regularRecipeState", recipes,
                Scanners.scanRegularRecipe, startedAt, maxMs, maxItems) then
                return false
            end
        end
        job.phase = "craftRecipes"
        return false
    end

    if job.phase == "craftRecipes" then
        if job.manager then
            local recipes = job.craftRecipes
            if recipes == nil then
                recipes = Records.callValue(job.manager, "getAllCraftRecipes")
                job.craftRecipes = recipes
            end
            if not Scanners.stepRecipeCollection(job, state, "craftRecipeState", recipes,
                Scanners.scanCraftRecipe, startedAt, maxMs, maxItems) then
                return false
            end
        end
        job.phase = "evolvedRecipes"
        return false
    end

    if job.phase == "evolvedRecipes" then
        if job.manager then
            local recipes = job.evolvedRecipes
            if recipes == nil then
                recipes = Records.callValue(job.manager, "getAllEvolvedRecipesList")
                if recipes == nil then
                    recipes = Records.callValue(job.manager, "getAllEvolvedRecipes")
                end
                job.evolvedRecipes = recipes
            end
            if not Scanners.stepRecipeCollection(job, state, "evolvedRecipeState", recipes,
                Scanners.scanEvolvedRecipe, startedAt, maxMs, maxItems) then
                return false
            end
        end
        job.phase = "runtimeSources"
        return false
    end

    if job.phase == "runtimeSources" then
        if not Scanners.stepRuntimeSources(job, state, maxItems, maxMs, startedAt) then
            return false
        end
        job.phase = "finalize"
        return false
    end

    finishRebuild(job)
    return true
end

function Availability.rebuild(allItems)
    local job = Availability.beginRebuild(allItems)
    while not Availability.stepRebuild(job, math.max(1, job.total)) do end
    return Availability.state
end

function Availability.ensureBuilt(allItems)
    if Availability.state.building then
        return Availability.state
    end
    if not Availability.state.built then
        return Availability.rebuild(allItems)
    end
    return Availability.state
end

function Availability.get(fullType)
    Availability.ensureBuilt()
    local state = Availability.state
    local item, resolved = Records.resolveItem(state, fullType)
    resolved = resolved ~= "" and resolved or Records.trim(fullType)
    if item then Records.importProjectedLootEvidence(state, item) end
    local record = state.records[resolved]
    local channels = {}
    local references = {}
    local exclusions = {}
    local engineSignals = {}
    local recordRarity, raritySource, rarityConfidence, rarityEvidence
    if record then
        for channel in pairs(record.channels) do channels[#channels + 1] = channel end
        references = Records.copyList(record.references)
        exclusions = Records.copyList(record.exclusions)
        engineSignals = Records.copyList(record.engineSignals)
        recordRarity, raritySource, rarityConfidence, rarityEvidence = Records.lootRarity(record)
    else
        recordRarity, raritySource, rarityConfidence, rarityEvidence = Records.lootRarity(nil)
    end
    PC_Util.sort(channels, _sortAsc)
    PC_Util.sort(references, _sortAsc)
    PC_Util.sort(exclusions, _sortAsc)
    PC_Util.sort(engineSignals, _sortAsc)

    local status = #exclusions > 0 and "excluded"
        or #channels > 0 and "obtainable" or "uncertain"
    local labels = {}
    for _, channel in ipairs(channels) do
        labels[#labels + 1] = Availability.CHANNEL_LABELS[channel] or channel
    end
    local reason = "no runtime acquisition evidence was found"
    if status == "excluded" then
        reason = "hard exclusion: " .. table.concat(exclusions, "; ")
    elseif status == "obtainable" then
        reason = "runtime acquisition evidence: " .. table.concat(labels, ", ")
    end

    return {
        fullType = resolved,
        status = status,
        obtainable = status == "obtainable",
        confidence = status == "excluded" and 1.0 or status == "obtainable" and 0.99 or 0.0,
        channels = channels,
        channelLabels = labels,
        references = references,
        exclusions = exclusions,
        engineSignals = engineSignals,
        rarity = recordRarity,
        raritySource = raritySource,
        rarityConfidence = rarityConfidence,
        rarityEvidence = rarityEvidence,
        reason = reason,
        source = "MarketSense.ItemAvailability v" .. tostring(Availability.VERSION),
    }
end

function Availability.isEligible(fullType)
    return Availability.get(fullType).status == "obtainable"
end

function Availability.getSummary()
    Availability.ensureBuilt()
    return {
        version = Availability.VERSION,
        built = Availability.state.built == true,
        itemCount = Availability.state.itemCount,
        sourceCount = Availability.state.sourceCount,
        counts = Core.shallowCopy(Availability.state.counts),
        engineSignals = Core.shallowCopy(Availability.state.engineSignals),
    }
end

return Availability
