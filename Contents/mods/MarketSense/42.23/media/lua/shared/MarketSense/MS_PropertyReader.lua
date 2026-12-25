require "MarketSense/MS_RuntimeCache"
require "MarketSense/MS_WorldObjectEvidence"
require "MarketSense/MS_ItemCapabilities"
require "MarketSense/MS_PropertyReader_Signals"
require "MarketSense/MS_PropertyReader_Facts_Definition"
require "MarketSense/MS_PropertyReader_Facts_Runtime"
require "MarketSense/MS_PropertyReader_Facts_Fluid"
require "MarketSense/MS_PropertyReader_ContextModel"
require "MarketSense/MS_FoodVariantEvidence"

MarketSense = MarketSense or {}
MarketSense.PropertyReader = MarketSense.PropertyReader or {}

local PropertyReader = MarketSense.PropertyReader
local Core = MarketSense.Core
local Cache = MarketSense.RuntimeCache
local WorldObjectEvidence = MarketSense.WorldObjectEvidence
local ItemCapabilities = MarketSense.ItemCapabilities
local DefinitionReader = require "MarketSense/MS_PropertyReader_Facts_Definition"
local RuntimeReader = require "MarketSense/MS_PropertyReader_Facts_Runtime"
local FluidReader = require "MarketSense/MS_PropertyReader_Facts_Fluid"
local ContextModel = require "MarketSense/MS_PropertyReader_ContextModel"
local FoodVariantEvidence = require "MarketSense/MS_FoodVariantEvidence"

local function mergeFacts(target, values)
    for key, value in pairs(values or {}) do
        target[key] = value
    end
end

local function readFacts(scriptItem, instance, inventoryItem, moduleName, typeName)
    local facts = {}
    mergeFacts(facts, DefinitionReader.read(scriptItem, moduleName, typeName))
    mergeFacts(facts, RuntimeReader.read(scriptItem, instance, inventoryItem, facts))
    mergeFacts(facts, FluidReader.read(instance or scriptItem, scriptItem, inventoryItem == nil))
    return facts
end

local function enrichContext(context)
    -- WorldObjectSprite is the bridge between an item script and the actual
    -- placeable object. Read its PZ PropertyContainer once and derive a
    -- reusable capability record. These are interface facts only; they do
    -- not mutate the item's native PZ categories or pricing inputs.
    context.worldObjectEvidence = WorldObjectEvidence.read(context.worldObjectSprite)
    context.capabilities = ItemCapabilities.analyze(context)
    context.capabilitySet = context.capabilities.capabilitySet
    context.capabilityRequirements = context.capabilities.requirements
    context.capabilityRequirementSet = context.capabilities.requirementSet
    context.capabilityEvidence = context.capabilities.evidence
    return context
end

local function buildVariantContext(fullType)
    return PropertyReader.buildContext(fullType, nil, true)
end

local function isLiveInstanceContext(context)
    if type(context) ~= "table" or context.isInventoryItemInstance ~= true then
        return false
    end

    -- ContextModel now records this directly. The trace check keeps old
    -- cached contexts safe while a running session migrates to the new field.
    if context.isTemporary == true then
        return false
    end
    if context.foodFactTrace and context.foodFactTrace.isTemporary == true then
        return false
    end
    return true
end

function PropertyReader.buildContext(scriptItemOrFullType, inventoryItem, skipFoodVariantEvidence)
    if type(scriptItemOrFullType) == "table" and scriptItemOrFullType.fullType and scriptItemOrFullType.item ~= nil then
        return scriptItemOrFullType
    end

    local scriptItem = nil
    local fullType = nil
    local instance = inventoryItem
    local isTemporary = false

    if type(scriptItemOrFullType) == "string" then
        fullType = scriptItemOrFullType
        -- A cached context is definition-level data. An explicit inventory
        -- instance carries live state (condition, weight, etc.) and must
        -- always be read afresh.
        if inventoryItem == nil then
            local cached = Cache.getContext(fullType)
            if cached and isLiveInstanceContext(cached) then
                cached = nil
            end
            if cached then
                if cached.foodVariantEvidence == nil and not skipFoodVariantEvidence then
                    FoodVariantEvidence.apply(cached, buildVariantContext)
                    Cache.setContext(cached.fullType or fullType, cached)
                end
                return Core.deepCopy(cached)
            end
        end
        scriptItem = Core.findScriptItem(fullType)
    else
        scriptItem = scriptItemOrFullType
        fullType = Core.safeString(scriptItem, { "getFullName", "getName" }, "")
    end

    local moduleName, typeName = Core.splitFullType(fullType)
    if scriptItem then
        local readModuleName = Core.safeString(scriptItem, "getModuleName", moduleName)
        if readModuleName ~= "" then moduleName = readModuleName end
        local readTypeName = Core.safeString(scriptItem, { "getName", "getTypeString", "getDisplayName" }, typeName)
        if readTypeName ~= "" then typeName = readTypeName end
        if moduleName ~= "" and moduleName ~= "Unknown" and typeName ~= "" then
            fullType = moduleName .. "." .. typeName
        end
    end

    if not instance then
        instance = Core.createTemporaryInstance(fullType)
        isTemporary = instance ~= nil
    end

    local facts = readFacts(scriptItem, instance, inventoryItem, moduleName, typeName)
    local context = ContextModel.build(
        facts, scriptItem, fullType, moduleName, typeName, instance, isTemporary
    )
    enrichContext(context)
    if not skipFoodVariantEvidence then
        FoodVariantEvidence.apply(context, buildVariantContext)
    end

    if isTemporary then Core.releaseTemporaryInstance(instance) end
    -- An explicit inventory instance is live state, not a reusable item
    -- definition. Caching it would let a later static lookup inherit its
    -- vessel, condition, freshness, or exact-price behavior.
    if inventoryItem == nil then
        Cache.setContext(context.fullType, context)
    end
    return Core.deepCopy(context)
end

return PropertyReader
