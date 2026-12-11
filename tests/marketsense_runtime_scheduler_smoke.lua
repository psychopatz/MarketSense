local T = require "tests/support/test"
T.addPackagePaths()

_G.unpack = _G.unpack or table.unpack
local written = {}
local function splitLines(source)
    local normalized = string.gsub(tostring(source or ""), "\r\n", "\n")
    local lines, pos, len = {}, 1, #normalized
    while pos <= len do
        local nl = string.find(normalized, "\n", pos, true)
        if not nl then
            lines[#lines + 1] = string.sub(normalized, pos, len)
            break
        end
        lines[#lines + 1] = string.sub(normalized, pos, nl - 1)
        pos = nl + 1
    end
    return lines
end
_G.getModStorage = function()
    return {
        reader = function(_, path)
            local source = written[path]
            if not source then return nil end
            local lines = splitLines(source)
            local position = 0
            return {
                readLine = function()
                    position = position + 1
                    return lines[position]
                end,
                close = function() end,
            }
        end,
        writer = function(_, path)
            return {
                write = function(_, content) written[path] = content end,
                close = function() end,
            }
        end,
    }
end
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
        PriceMultiplierPercent = 100,
    },
}
initModDataHandlers[1]()
local doubledPrice = api.GetPrice("Base.SchedulerProbe")
T.truthy(doubledPrice > basePrice,
    "OnInitGlobalModData hydrates SandboxVars.MarketSense and refreshes catalog prices")

mainMenuHandlers[1]()
T.equal(MarketSense.RuntimeCache.getStats().details, 0,
    "OnMainMenuEnter clears MarketSense RuntimeCache")

T.finish("marketsense_runtime_scheduler_smoke")
