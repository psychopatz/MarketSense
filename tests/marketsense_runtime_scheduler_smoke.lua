local T = require "tests/support/test"
T.addPackagePaths()

_G.unpack = _G.unpack or table.unpack
local mem = T.installMemoryStorage()
_G.getActivatedMods = function() return {} end

local handlers = {}
local removed = {}
_G.Events = {
    OnTick = {
        Add = function(handler) handlers[#handlers + 1] = handler end,
        Remove = function(handler) removed[handler] = true end,
    },
}

local items = {}
local collection = {}
function collection:size() return #items end
function collection:get(index) return items[index + 1] end
_G.getAllItems = function() return collection end
_G.getScriptManager = function()
    return {
        getAllCraftRecipes = function() return nil end,
        getAllRecipes = function() return nil end,
    }
end

local api = assert(T.load("MarketSense/MS_PublicAPI.lua"))
local registry = assert(MarketSense.ItemsRegistry)

local initial = assert(api.EnsureRuntimeRegistryLoaded(false))
T.equal(initial.total, 0, "cold boot does not synchronously rebuild the catalog")
T.equal(#handlers, 1, "cold boot schedules one rebuild handler")
T.falsy(registry.state.rebuildInProgress, "empty live tables do not start a rebuild")

handlers[1]()
T.falsy(registry.state.rebuildInProgress, "readiness probe waits for live items")

local item = {}
function item:getFullName() return "Base.SchedulerProbe" end
function item:getModuleName() return "Base" end
function item:getName() return "SchedulerProbe" end
function item:getDisplayCategory() return "Tool" end
function item:getDisplayName() return "Scheduler Probe" end
function item:getTooltip() return "" end
function item:getObsolete() return false end
function item:isHidden() return false end
function item:canSpawnAsLoot() return true end
function item:isCraftRecipeProduct() return false end
function item:canBeForaged() return false end
items[1] = item

handlers[1]()
T.falsy(registry.state.rebuildInProgress, "first stable probe does not start a rebuild")
handlers[1]()
T.truthy(registry.state.rebuildInProgress, "second stable probe starts the deferred rebuild")
T.equal(registry.state.rebuildJob.phase, "availability",
    "deferred rebuild begins with the availability phase")
T.equal(registry.state.rebuildJob.availabilityJob.index, 1,
    "availability work advances only one bounded batch")
T.equal(#removed, 0, "rebuild handler remains attached while work is pending")

for _ = 1, 24 do handlers[1]() end
T.falsy(registry.state.rebuildInProgress,
    "scheduled rebuild completes without blocking the caller")
T.falsy(registry.state.rebuildPending,
    "completed scheduled rebuild clears the pending state")
T.truthy(registry.state.catalog and registry.state.catalog.total >= 1,
    "completed scheduled rebuild publishes the generated catalog")

-- Verify runtime SandboxVars hydration & OnMainMenuEnter session reset hooks
local initModDataHandlers = {}
local mainMenuHandlers = {}
_G.Events.OnInitGlobalModData = {
    Add = function(fn) initModDataHandlers[#initModDataHandlers + 1] = fn end,
}
_G.Events.OnMainMenuEnter = {
    Add = function(fn) mainMenuHandlers[#mainMenuHandlers + 1] = fn end,
}
_G.Events.OnGameBoot = { Add = function() end }
_G.Events.OnGameStart = { Add = function() end }
_G.Events.OnServerStarted = { Add = function() end }
_G.Events.OnResetLua = { Add = function() end }

T.load("MarketSense/MS_RegistryHook.lua")
T.equal(#initModDataHandlers, 1, "MS_RegistryHook registers OnInitGlobalModData sandbox refresh")
T.equal(#mainMenuHandlers, 1, "MS_RegistryHook registers OnMainMenuEnter session reset")

local basePrice = api.GetPrice("Base.SchedulerProbe")
T.truthy(basePrice > 0, "baseline catalog price computed")

_G.SandboxVars = {
    MarketSense = {
        GlobalPricePercent = 200,
        PriceVariationPercent = 0,
    },
}
initModDataHandlers[1]()
local doubledPrice = api.GetPrice("Base.SchedulerProbe")
T.truthy(doubledPrice > basePrice,
    "OnInitGlobalModData hydrates SandboxVars.MarketSense and refreshes catalog prices")

-- Verify fast-path instance pricing applies UsedConditionImpactPercent
local damagedProbe = {
    getConditionMax = function() return 10 end,
    getCondition = function() return 5 end,
}
local damagedPrice = api.GetPrice("Base.SchedulerProbe", damagedProbe)
T.truthy(damagedPrice > 0 and damagedPrice < doubledPrice,
    "GetPriceForInstance fast path scales damaged catalog item price")

-- Verify PZS1 shard was written under local/marketsense/
T.truthy(mem.files["local/marketsense/catalog.b.bin"] ~= nil
    or mem.files["local/marketsense/catalog.a.bin"] ~= nil,
    "MarketSense persisted unified PZS1 binary shard via Core StoreManager")

mainMenuHandlers[1]()
T.equal(MarketSense.RuntimeCache.getStats().details, 0,
    "OnMainMenuEnter clears MarketSense RuntimeCache")

-- Verify Main Menu OnFETick auto-population survives OnMainMenuEnter (no manual Generate needed!)
local feHandlers = {}
local feRemoved = {}
_G.Events.OnFETick = {
    Add = function(fn) feHandlers[#feHandlers + 1] = fn end,
    Remove = function(fn) feRemoved[fn] = true end,
}
-- Clear persisted PZS1 shards & reset registry to simulate cold install on Main Menu
mem = T.installMemoryStorage()
registry.state.loaded = false
registry.state.catalog = nil
registry.state.rebuildPending = false
registry.state.rebuildScheduled = false
registry.state.rebuildInProgress = false
registry.state.readyProbeCount = 0
registry.state.lastReadyItemCount = nil

local coldCatalog = assert(api.EnsureRuntimeRegistryLoaded(false))
T.equal(coldCatalog.total, 0, "cold boot starts with 0 items before OnFETick")
T.equal(#feHandlers, 1, "cold boot attaches OnFETick handler for Main Menu auto-populate")

-- PZ immediately fires OnMainMenuEnter after OnGameBoot: rebuild MUST NOT be cancelled!
mainMenuHandlers[1]()
T.truthy(registry.state.rebuildPending == true,
    "OnMainMenuEnter preserves pending catalog auto-populate")
T.truthy(api.GetCatalogBuildProgress().pending == true,
    "GetCatalogBuildProgress reports pending before completion")

-- Main Menu OnFETick MUST wait for loot distribution tables before building
-- (otherwise MS_ItemAvailability drops ~2,400 loot-only items).
_G.ProceduralDistributions = nil
_G.SuburbsDistributions = nil
_G.Distributions = nil
for _ = 1, 6 do feHandlers[1]() end
T.falsy(registry.state.rebuildInProgress,
    "OnFETick waits for loot distribution tables before starting rebuild")
T.truthy(registry.state.rebuildPending == true,
    "rebuild remains pending while loot tables are unloaded")

-- Once loot distributions populate, OnFETick completes auto-population cleanly.
_G.ProceduralDistributions = { list = { CrateTools = { items = { "Base.SchedulerProbe", 5 } } } }
for _ = 1, 24 do feHandlers[1]() end
T.falsy(registry.state.rebuildPending, "OnFETick completes auto-population once loot tables are ready")
T.truthy(registry.state.catalog and registry.state.catalog.total >= 1,
    "OnFETick auto-populated catalog without clicking Generate")
T.equal(api.GetCatalogBuildProgress().percent, 100,
    "GetCatalogBuildProgress reports 100% after auto-populate")

-- Verify ExportLiveParitySnapshot writes structured JSON to LocalStore (including worldGenSeed)
_G.WorldGenParams = { INSTANCE = { getSeedString = function() return "TestWorldSeedXYZ" end } }
local expOk, expHint, expSnap = api.ExportLiveParitySnapshot()
T.truthy(expOk == true, "ExportLiveParitySnapshot succeeds via LocalStore")
T.truthy(type(expSnap) == "table" and expSnap.schema == "MarketSense.LiveParitySnapshot",
    "ExportLiveParitySnapshot emits MarketSense.LiveParitySnapshot schema")
T.equal(expSnap.worldGenSeed, "TestWorldSeedXYZ",
    "ExportLiveParitySnapshot captures active WorldGenParams seed")
T.truthy((expSnap.itemCount or 0) >= 1 and type(expSnap.items[1]) == "table",
    "ExportLiveParitySnapshot includes catalog items")
T.truthy(type(expSnap.items[1].finalPrice) == "number",
    "ExportLiveParitySnapshot includes finalPrice")
local LocalStore = require "PsychopatzCore/Storage/PsychopatzLocalStore"
local loadedSnap = LocalStore.loadJson("marketsense", "live_parity_snapshot.json")
T.truthy(type(loadedSnap) == "table" and loadedSnap.itemCount == expSnap.itemCount,
    "live_parity_snapshot.json persists cleanly through PsychopatzLocalStore")

T.finish("marketsense_runtime_scheduler_smoke")
