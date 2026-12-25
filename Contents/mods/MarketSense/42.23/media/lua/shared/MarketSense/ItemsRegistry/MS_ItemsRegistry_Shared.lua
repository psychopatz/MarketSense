local PC_Util = require "PsychopatzCore/Collections/PC_Util"
local Shared = {}

MarketSense = MarketSense or {}
require "MarketSense/MS_Config"
require "MarketSense/MS_Core"
require "MarketSense/MS_TagUtils"
require "MarketSense/MS_Pricing"
require "MarketSense/MS_Stock"
require "MarketSense/signatures/tags/MS_TagMapper"

MarketSense.ItemsRegistry = MarketSense.ItemsRegistry or {}
local Registry = MarketSense.ItemsRegistry

Registry.SCHEMA_VERSION = 6
Registry.GENERATOR_VERSION = 5
Registry.PRICING_HEURISTIC_VERSION = 33
Registry.SIGNATURE_VERSION = "market-sense-v27-loot-ready-rebuild"
Registry.STORE_ID = "marketsense.catalog"
Registry.STORE_NAMESPACE = "marketsense"
Registry.STORE_BASE_NAME = "catalog"
Registry.OUTPUT_HINT = "Zomboid/mod_storage/psychopatzcore/local/marketsense/catalog.{a,b}.bin"
Registry.FE_REBUILD_ITEMS_PER_TICK = 64
Registry.FE_REBUILD_BUDGET_MS = 8

Registry.state = Registry.state or {
    loaded = false,
    activeModsHash = nil,
    catalog = nil,
    lastCatalog = nil,
    deferredRebuild = false,
    rebuildPending = false,
    rebuildScheduled = false,
    rebuildInProgress = false,
    rebuildJob = nil,
    rebuildReason = nil,
    readyProbeCount = 0,
    lastReadyItemCount = nil,
    stale = false,
    intrinsicConfigHash = nil,
    pricingPolicyHash = nil,
    appliedPricingRevision = nil,
}

-- These limits keep registry work smooth and non-blocking: Main Menu OnFETick
-- finishes signature-bump rebuilds rapidly while in-game OnTick keeps a tight
-- cooperative frame budget.
Registry.FE_REBUILD_ITEMS_PER_TICK = 128
Registry.FE_REBUILD_BUDGET_MS = 16
Registry.REBUILD_ITEMS_PER_TICK = 24
Registry.REBUILD_READY_STABLE_TICKS = 2
Registry.REBUILD_BUDGET_MS = 3

local Text = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_Text"
local State = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_State"
local Domain = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_Domain"

for key, value in pairs(Text) do Shared[key] = value end
for key, value in pairs(State) do Shared[key] = value end
for key, value in pairs(Domain) do Shared[key] = value end

Shared.Registry = Registry
Shared.Core = MarketSense.Core
Shared.TagUtils = MarketSense.TagUtils
Shared.Pricing = MarketSense.Pricing
Shared.Stock = MarketSense.Stock
Shared.Config = MarketSense.ItemRuntimeConfig

local INTRINSIC_POLICY_KEYS = {
    economyPreset = true,
    baseMultiplier = true,
    globalPricePercent = true,
    globalStockPercent = true,
    globalMultiplier = true,
    globalValue = true,
    rarePremiumMultiplier = true,
    rareItemPremiumPercent = true,
    conditionImpactMultiplier = true,
    usedConditionImpactPercent = true,
    categoryMultipliers = true,
    variationEnabled = true,
    variationStrength = true,
    variationPercent = true,
    variationSalt = true,
    variationAbsoluteOverrides = true,
    openedPenalty = true,
    sealedPreservationMultiplier = true,
    categoryBands = true,
    vesselPricing = true,
    sandboxVars = true,
    marketModifiers = true,
}

local function _sortAsc(left, right)
    return left < right
end

local function _sortKeyStr(left, right)
    return tostring(left) < tostring(right)
end

local function appendConfigSignature(parts, prefix, value, seen, excluded)
    local valueType = type(value)
    if valueType == "function" or valueType == "userdata" or valueType == "thread" then
        return
    end
    if valueType ~= "table" then
        parts[#parts + 1] = prefix .. "=" .. tostring(value)
        return
    end
    if seen[value] then return end
    seen[value] = true

    local keys = {}
    for key in pairs(value) do keys[#keys + 1] = key end
    PC_Util.sort(keys, _sortKeyStr)
    for _, key in ipairs(keys) do
        local keyText = tostring(key)
        if keyText ~= "MasterList" and keyText ~= "ItemRegistryRevision"
            and keyText ~= "pricingRevision"
            and not (excluded and excluded[keyText]) then
            appendConfigSignature(parts, prefix .. "." .. keyText, value[key], seen, excluded)
        end
    end
end

function Shared.buildPricingConfigHash()
    local parts = {}
    appendConfigSignature(parts, "runtime", Shared.Config or {}, {})
    PC_Util.sort(parts, _sortAsc)
    return Text.stableHash(parts)
end

-- Intrinsic inputs are the expensive item facts and raw scoring model. Policy
-- controls are intentionally excluded so changing sandbox prices only
-- invalidates cheap finalization, not the 4k-item definition scan.
function Shared.buildIntrinsicConfigHash()
    local parts = {}
    appendConfigSignature(parts, "runtime", Shared.Config or {}, {}, INTRINSIC_POLICY_KEYS)
    PC_Util.sort(parts, _sortAsc)
    return Text.stableHash(parts)
end

return Shared
