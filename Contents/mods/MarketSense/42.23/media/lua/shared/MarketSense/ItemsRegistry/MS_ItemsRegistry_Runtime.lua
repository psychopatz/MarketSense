local Shared = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_Shared"
local IO = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_IO"
local Build = require "MarketSense/ItemsRegistry/MS_ItemsRegistry_Build"
local Availability = require "MarketSense/MS_ItemAvailability"

local Runtime = {}
local Registry = Shared.Registry
local TagUtils = Shared.TagUtils
local Config = Shared.Config

local REBUILD_TICK_ID = "marketsense.items_registry.rebuild"

local function currentPricingRevision()
    local cfg = MarketSense and MarketSense.ItemRuntimeConfig or Config
    return tonumber(cfg and cfg.pricingRevision) or 0
end

local function cachedAvailability(fullType, stale)
    return {
        fullType = fullType,
        status = stale and "stale_cache" or "cached",
        obtainable = true,
        confidence = 0,
        channels = {},
        references = {},
        exclusions = {},
        engineSignals = {},
        reason = stale and "using the previous runtime cache while live data is loading"
            or "using persisted PZS1 runtime catalog",
        source = "PsychopatzCore ModStorage PZS1",
    }
end

local function populateCatalog(catalogData, activeState, options)
    options = options or {}
    local cacheOnly = options.cacheOnly == true
    local stale = options.stale == true
    local runtimeRules = Shared.ensureRuntimeRules()
    if runtimeRules and runtimeRules.loadFromFile then
        runtimeRules.loadFromFile(false)
    end
    local hasRulesOverride = runtimeRules ~= nil and type(runtimeRules.getOverride) == "function"
    local hasRulesSkip = runtimeRules ~= nil and type(runtimeRules.shouldSkip) == "function"
    local tagMapper = MarketSense.TagMapper
    local pricingRev = currentPricingRevision()

    local catalog = {
        items = {},
        total = 0,
        modules = {},
        categories = {},
        tags = {},
        files = { { path = "local/marketsense/catalog.bin" } },
        groupCount = #(catalogData and catalogData.groups or {}),
        activeModsHash = activeState.activeModsHash,
        intrinsicConfigHash = catalogData and catalogData.intrinsicConfigHash or Shared.buildIntrinsicConfigHash(),
        generatedAt = catalogData and catalogData.generatedAt or nil,
        source = cacheOnly and (stale and "stale-pzs1-cache" or "pzs1-cache") or "live-cache",
        stale = stale,
    }

    local minPrice = (Config and Config.pricing and Config.pricing.minPrice) or 1
    local catalogItems = catalog.items
    local catalogModules = catalog.modules
    local catalogCategories = catalog.categories
    local catalogTags = catalog.tags

    for _, group in ipairs(catalogData and catalogData.groups or {}) do
        if Shared.isOriginActive(group.origin, activeState.activeModSet) then
            local baseTags = TagUtils.unique(group.tags or {})
            local groupPrimary = Shared.getPrimaryTag(baseTags)
            local groupCategory = group.category or TagUtils.categoryFromPrimary(groupPrimary)
            local groupExpandedTags = TagUtils.expandHierarchy(baseTags)
            local groupHierarchy = (tagMapper and tagMapper.getDefinition and tagMapper.getDefinition(groupPrimary)) or {
                subcategory = group.subcategory or "General",
                leaf = group.leaf or groupPrimary,
                primaryPrefix = group.primaryPrefix,
            }

            for _, row in ipairs(group.items or {}) do
                local fullType = tostring(row[1] or "")
                if fullType ~= "" then
                    local skip = hasRulesSkip and runtimeRules.shouldSkip(fullType) or false
                    local availability = cacheOnly
                        and cachedAvailability(fullType, stale)
                        or Availability.get(fullType)
                    if availability.status ~= "obtainable" then
                        skip = skip or not cacheOnly
                    end
                    if not skip then
                        local score = tonumber(row[2]) or minPrice
                        local itemOverride = hasRulesOverride and runtimeRules.getOverride(fullType) or nil
                        local liveEntry
                        if itemOverride == nil then
                            local baseData = {
                                item = fullType,
                                intrinsicScore = score,
                                basePrice = score,
                                rawScore = score,
                                tags = baseTags,
                                stockRange = {
                                    min = math.max(0, tonumber(row[3]) or 0),
                                    max = math.max(0, tonumber(row[4]) or 0),
                                },
                                vesselPricing = row[5],
                                isActualLiquid = row[6] == true,
                                foodState = row[7],
                                availability = availability,
                                subcategory = group.subcategory,
                                leaf = group.leaf,
                                primaryPrefix = group.primaryPrefix,
                            }
                            liveEntry = Build.buildLiveEntry(
                                fullType, baseData, group.origin,
                                groupCategory, groupPrimary,
                                baseTags, groupExpandedTags, groupHierarchy
                            )
                        else
                            local baseData = {
                                item = fullType,
                                intrinsicScore = score,
                                basePrice = score,
                                rawScore = score,
                                tags = Shared.copyArray(baseTags),
                                stockRange = {
                                    min = math.max(0, tonumber(row[3]) or 0),
                                    max = math.max(0, tonumber(row[4]) or 0),
                                },
                                vesselPricing = Shared.Core.deepCopy(row[5]),
                                isActualLiquid = row[6] == true,
                                foodState = row[7],
                            }
                            local liveData = Build.applyRuntimeOverride(fullType, baseData, runtimeRules)
                            liveData.availability = availability
                            liveEntry = Build.buildLiveEntry(fullType, liveData, group.origin, nil, nil)
                        end
                        catalogItems[fullType] = liveEntry
                        catalog.total = catalog.total + 1
                        catalogModules[liveEntry.moduleName] = (catalogModules[liveEntry.moduleName] or 0) + 1
                        catalogCategories[liveEntry.category] = (catalogCategories[liveEntry.category] or 0) + 1
                        local entryTags = liveEntry.tags
                        for tIdx = 1, #entryTags do
                            local tag = entryTags[tIdx]
                            catalogTags[tag] = (catalogTags[tag] or 0) + 1
                        end
                    end
                end
            end
        end
    end

    -- Share one authoritative catalog table (zero duplicate 4,400-item MasterList deepCopy).
    MarketSense.Config = MarketSense.Config or {}
    MarketSense.Config.MasterList = catalogItems
    MarketSense.Config.ItemRegistryRevision = (tonumber(MarketSense.Config.ItemRegistryRevision) or 0) + 1

    Registry.state.loaded = true
    Registry.state.activeModsHash = activeState.activeModsHash
    Registry.state.intrinsicConfigHash = catalog.intrinsicConfigHash
    Registry.state.appliedPricingRevision = pricingRev
    Registry.state.catalog = catalog
    Registry.state.lastCatalog = catalogData
    Registry.state.stale = stale
    Registry.state.knownSnapshot = nil

    return catalog
end

-- O(1) revision check; only runs the zero-copy O(n) arithmetic pass when
-- SandboxVars or MarketModifiers actually changed pricingRevision.
function Runtime.refreshCatalogPrices()
    local catalog = Registry.state.catalog
    if type(catalog) ~= "table" or type(catalog.items) ~= "table" then
        return false
    end

    local currentRev = currentPricingRevision()
    if Registry.state.appliedPricingRevision == currentRev then
        return false
    end

    local finalizeFast = Shared.Pricing and Shared.Pricing.finalizeCatalogEntryPrice
    local finalizeFull = Shared.Pricing and Shared.Pricing.finalizeIntrinsicSnapshot
    local cfg = MarketSense and MarketSense.ItemRuntimeConfig or Config
    local globalStockMult = tonumber(cfg and cfg.stock and cfg.stock.globalMultiplier) or 1.0
    local stockCap = tonumber(cfg and cfg.stock and cfg.stock.maxCap) or 100
    local policyEngine = MarketSense and MarketSense.PolicyEngine or nil
    local compiled = policyEngine and type(policyEngine.GetCompiled) == "function"
        and policyEngine.GetCompiled() or nil
    local pCats = compiled and compiled.categories or nil
    local pSubs = compiled and compiled.subcategories or nil
    local pMods = compiled and compiled.mods or nil
    local pItems = compiled and compiled.items or nil
    local eligibilityChanged = false

    for fullType, entry in pairs(catalog.items) do
        if type(finalizeFast) == "function" then
            local price, sourceLabel = finalizeFast(entry)
            if price ~= nil then
                entry.price = price
                entry.pricingSource = sourceLabel or "intrinsic-cache"
            end
        elseif type(finalizeFull) == "function" then
            local details = finalizeFull(entry, false)
            if type(details) == "table" then
                entry.price = tonumber(details.price) or entry.price or 0
                entry.pricingSource = details.source or "intrinsic-cache"
            end
        end

        -- Live stock scaling (global * category * subcategory * mod, or exact item stock override)
        local baseStock = entry.baseStock
        if type(baseStock) == "table" and type(entry.stock) == "table" then
            local itemRule = pItems and pItems[fullType] or nil
            if itemRule and type(itemRule.stock) == "table" then
                local sMax = itemRule.stock.max ~= nil and itemRule.stock.max or baseStock.max
                local sMin = itemRule.stock.min ~= nil and itemRule.stock.min or baseStock.min
                if sMin > sMax then sMin = sMax end
                entry.stock.min = math.max(0, sMin)
                entry.stock.max = math.max(0, sMax)
            else
                local stockMult = globalStockMult
                local catRule = pCats and pCats[entry.category] or nil
                if catRule and catRule.stockMult then stockMult = stockMult * catRule.stockMult end
                local subRule = pSubs and pSubs[tostring(entry.category or "Misc") .. "." .. tostring(entry.subcategory or "General")] or nil
                if subRule and subRule.stockMult then stockMult = stockMult * subRule.stockMult end
                local modRule = pMods and (pMods[entry.sourceModId] or pMods[entry.moduleName]) or nil
                if modRule and modRule.stockMult then stockMult = stockMult * modRule.stockMult end
                local scaledMax = math.min(stockCap, math.max(0, math.floor((baseStock.max * stockMult) + 0.5)))
                local scaledMin = math.min(scaledMax, math.max(0, math.floor((baseStock.min * stockMult) + 0.5)))
                entry.stock.min = scaledMin
                entry.stock.max = scaledMax
            end
        end

        -- Live mid-game whitelist/blacklist/disabled-mod eligibility toggle (no 4k rebuild!)
        local wasBlocked = entry.policyBlocked == true
        local nowBlocked = policyEngine and type(policyEngine.IsEntryBlocked) == "function"
            and policyEngine.IsEntryBlocked(entry) == true or false
        if nowBlocked ~= wasBlocked then
            entry.policyBlocked = nowBlocked
            eligibilityChanged = true
        end
    end

    if eligibilityChanged then
        MarketSense.Config = MarketSense.Config or {}
        MarketSense.Config.ItemRegistryRevision = (tonumber(MarketSense.Config.ItemRegistryRevision) or 0) + 1
        Registry.state.queryIndex = nil
    end

    Registry.state.appliedPricingRevision = currentRev
    Registry.state.knownSnapshot = nil
    return true
end

function Runtime.loadCatalogFromCache()
    local activeState = Shared.buildActiveModState()
    local catalogData = IO.loadCatalog()
    local valid, reason = IO.validateCatalog(catalogData, activeState)
    if not valid then
        Shared.debugLog("Catalog shard load skipped (" .. tostring(reason) .. ")")
        return nil
    end
    Shared.debugLog("Loading MarketSense PZS1 catalog from " .. Registry.OUTPUT_HINT
        .. " using hash " .. tostring(activeState.activeModsHash))
    return populateCatalog(catalogData, activeState, { cacheOnly = true })
end

local function prepareRebuild()
    local runtimeRules = Shared.ensureRuntimeRules()
    if runtimeRules and runtimeRules.reset then
        runtimeRules.reset()
        runtimeRules.loaded = false
    end

    if MarketSense.YieldResolver and type(MarketSense.YieldResolver.clear) == "function" then
        MarketSense.YieldResolver.clear()
    end
end

local function persistGeneratedItems(generatedItems, reason, activeState, previousCatalog)
    local rebuildReason = tostring(reason or "rebuild")
    activeState = activeState or Shared.buildActiveModState()
    previousCatalog = previousCatalog or IO.loadCatalog()

    Shared.log("Info", "Rebuilding MarketSense PZS1 catalog (" .. rebuildReason .. ") from live item data.")
    Shared.debugLog("Active mods hash: " .. tostring(activeState.activeModsHash))

    if not Shared.hasEntries(generatedItems) then
        Shared.log("Warn", "Runtime catalog rebuild produced no live items. Retaining previous cache if available.")
        if type(previousCatalog) == "table" and type(previousCatalog.groups) == "table" and #previousCatalog.groups > 0 then
            local fallback = populateCatalog(previousCatalog, activeState, {
                cacheOnly = true,
                stale = true,
            })
            Registry.state.loaded = false
            Registry.state.deferredRebuild = true
            return fallback, false
        end
        Registry.state.loaded = false
        Registry.state.deferredRebuild = true
        Registry.state.stale = true
        return Shared.buildEmptyCatalog(activeState, "runtime-rebuild-empty"), false
    end

    local mergedItems = generatedItems
    if type(previousCatalog) == "table" and type(previousCatalog.groups) == "table" and #previousCatalog.groups > 0 then
        mergedItems = Build.mergeStoredAndGenerated(IO.loadStoredItems(previousCatalog), generatedItems, activeState)
    end

    local grouped = Build.groupForWrite(mergedItems)
    if not Shared.hasEntries(grouped) then
        Shared.log("Warn", "Runtime catalog rebuild failed to group generated items.")
        if type(previousCatalog) == "table" and type(previousCatalog.groups) == "table" and #previousCatalog.groups > 0 then
            return populateCatalog(previousCatalog, activeState, {
                cacheOnly = true,
                stale = true,
            }), false
        end
        return Shared.buildEmptyCatalog(activeState, "runtime-rebuild-grouping-failed"), false
    end

    local sourceManifestHash = Shared.buildSourceManifestHash(mergedItems, activeState)
    local catalogData = Build.writeCatalog(grouped, activeState, sourceManifestHash)
    if type(catalogData) ~= "table" or type(catalogData.groups) ~= "table" or #catalogData.groups == 0 then
        Shared.log("Warn", "Runtime catalog rebuild could not persist PZS1 shard. Retaining previous cache if available.")
        if type(previousCatalog) == "table" and type(previousCatalog.groups) == "table" and #previousCatalog.groups > 0 then
            return populateCatalog(previousCatalog, activeState, {
                cacheOnly = true,
                stale = true,
            }), false
        end
        return Shared.buildEmptyCatalog(activeState, "runtime-rebuild-write-failed"), false
    end

    Registry.state.deferredRebuild = false
    Registry.state.stale = false
    Shared.log("Info", "Rebuilt MarketSense PZS1 catalog shard with "
        .. tostring(catalogData.itemTotal or 0) .. " items across "
        .. tostring(#catalogData.groups) .. " groups for "
        .. tostring(activeState.activeModsHash) .. ".")
    return populateCatalog(catalogData, activeState, { cacheOnly = true }), true
end

function Runtime.rebuildCache(reason)
    Runtime.cancelPendingRebuild()
    prepareRebuild()
    local generatedItems = Build.collectGeneratedItems()
    local activeState = Shared.buildActiveModState()
    local previousCatalog = IO.loadCatalog()
    local result = persistGeneratedItems(generatedItems, reason, activeState, previousCatalog)
    return result
end

local function removeRebuildHandler()
    local tickBus = PsychopatzCore and PsychopatzCore.TickBus or nil
    if tickBus and type(tickBus.Unsubscribe) == "function" then
        tickBus.Unsubscribe(REBUILD_TICK_ID)
    end
    local handler = Registry.state.rebuildHandler
    if handler and Events and Events.OnTick and type(Events.OnTick.Remove) == "function" then
        Events.OnTick.Remove(handler)
    end
    local feHandler = Registry.state.rebuildFEHandler
    if feHandler and Events and Events.OnFETick and type(Events.OnFETick.Remove) == "function" then
        Events.OnFETick.Remove(feHandler)
    end
    Registry.state.rebuildHandler = nil
    Registry.state.rebuildFEHandler = nil
    Registry.state.rebuildScheduled = false
end

function Runtime.cancelPendingRebuild()
    removeRebuildHandler()
    Registry.state.rebuildPending = false
    Registry.state.rebuildInProgress = false
    Registry.state.rebuildJob = nil
    Registry.state.rebuildReason = nil
    Registry.state.readyProbeCount = 0
    Registry.state.lastReadyItemCount = nil
end

function Runtime.getBuildProgress()
    local state = Registry.state or {}
    local job = state.rebuildJob
    local active = state.rebuildInProgress == true and type(job) == "table"
    local pending = state.rebuildPending == true
    local phase = active and tostring(job.phase or "items") or (pending and "waiting" or "idle")
    local total = active and (tonumber(job.total) or 0) or 0
    local processed = 0
    if active then
        if phase == "availability" and type(job.availabilityJob) == "table" then
            processed = tonumber(job.availabilityJob.index) or 0
            total = tonumber(job.availabilityJob.total) or total
        else
            processed = tonumber(job.index) or 0
        end
    end
    local percent = 0
    if total > 0 then
        percent = math.max(0, math.min(100, math.floor((processed / total) * 100 + 0.5)))
    elseif not active and not pending and state.loaded == true then
        percent = 100
    end
    return {
        active = active,
        pending = pending,
        phase = phase,
        processed = processed,
        total = total,
        percent = percent,
        reason = state.rebuildReason,
    }
end

local function hasNonEmptyTable(tbl)
    if type(tbl) ~= "table" then return false end
    for _ in pairs(tbl) do
        return true
    end
    return false
end

local function lootDistributionsReady()
    local proc = _G.ProceduralDistributions
    if type(proc) == "table" and hasNonEmptyTable(proc.list) then
        return true
    end
    if hasNonEmptyTable(_G.SuburbsDistributions) then
        return true
    end
    if hasNonEmptyTable(_G.Distributions) then
        return true
    end
    return false
end

local function liveDataReady(isFrontEnd)
    local itemCount = Build.getLiveItemCount and Build.getLiveItemCount() or 0
    if itemCount <= 0 then
        Registry.state.readyProbeCount = 0
        Registry.state.lastReadyItemCount = nil
        return false
    end

    -- Never build on the Main Menu (OnFETick) before PZ loads server loot
    -- distribution tables (ProceduralDistributions / SuburbsDistributions);
    -- otherwise MS_ItemAvailability misses ~2,400 loot-only items.
    if isFrontEnd == true and not lootDistributionsReady() then
        Registry.state.readyProbeCount = 0
        return false
    end

    local manager = nil
    if type(getScriptManager) == "function" then
        manager = getScriptManager()
    end
    if not manager and ScriptManager and ScriptManager.instance then
        manager = ScriptManager.instance
    end
    local managerReady = manager ~= nil
        and (type(manager.getAllCraftRecipes) == "function"
            or type(manager.getAllRecipes) == "function")
    if not managerReady then
        Registry.state.readyProbeCount = 0
        return false
    end

    if Registry.state.lastReadyItemCount == itemCount then
        Registry.state.readyProbeCount = (Registry.state.readyProbeCount or 0) + 1
    else
        Registry.state.lastReadyItemCount = itemCount
        Registry.state.readyProbeCount = 1
    end

    return Registry.state.readyProbeCount >= Registry.REBUILD_READY_STABLE_TICKS
end

local function runScheduledRebuild(isFrontEnd)
    if not Registry.state.rebuildPending then
        removeRebuildHandler()
        return
    end

    if not Registry.state.rebuildInProgress then
        if not liveDataReady(isFrontEnd) then return end

        prepareRebuild()
        local allItems = Build.getLiveItems and Build.getLiveItems() or nil
        local job = Build.beginGeneration(allItems)
        if job.invalid then
            Registry.state.readyProbeCount = 0
            Registry.state.lastReadyItemCount = nil
            return
        end
        job.reason = Registry.state.rebuildReason or "deferred"
        job.activeState = Shared.buildActiveModState()
        job.previousCatalog = IO.loadCatalog()
        Registry.state.rebuildJob = job
        Registry.state.rebuildInProgress = true
        Shared.log("Info", "Started deferred MarketSense PZS1 rebuild ("
            .. tostring(job.reason) .. ", " .. tostring(job.total or 0)
            .. " live script items, mode=" .. (isFrontEnd and "OnFETick" or "OnTick") .. ").")
    end

    local job = Registry.state.rebuildJob
    local batchSize = isFrontEnd and (Registry.FE_REBUILD_ITEMS_PER_TICK or 64)
        or (Registry.REBUILD_ITEMS_PER_TICK or 32)
    local budgetMs = isFrontEnd and (Registry.FE_REBUILD_BUDGET_MS or 8)
        or (Registry.REBUILD_BUDGET_MS or 3)
    local done = Build.stepGeneration(job, batchSize, budgetMs)
    if not done then return end

    Registry.state.rebuildInProgress = false
    Registry.state.rebuildJob = nil
    local liveCount = Build.getLiveItemCount and Build.getLiveItemCount() or job.total
    if liveCount ~= job.total then
        Shared.log("Warn", "Discarding MarketSense catalog rebuild because live item count changed from "
            .. tostring(job.total) .. " to " .. tostring(liveCount) .. ".")
        Registry.state.rebuildPending = true
        Registry.state.deferredRebuild = true
        Registry.state.readyProbeCount = 0
        Registry.state.lastReadyItemCount = nil
        return
    end
    local catalog, success = persistGeneratedItems(
        job.generated,
        job.reason,
        Shared.buildActiveModState(),
        job.previousCatalog
    )

    if success then
        Registry.state.rebuildPending = false
        Registry.state.deferredRebuild = false
        Registry.state.rebuildReason = nil
        Registry.state.stale = false
        Shared.log("Info", "Completed deferred MarketSense PZS1 rebuild with "
            .. tostring(catalog and catalog.total or 0) .. " items.")
        removeRebuildHandler()
    else
        Registry.state.rebuildPending = true
        Registry.state.deferredRebuild = true
        Registry.state.readyProbeCount = 0
        Registry.state.lastReadyItemCount = nil
    end
end

function Runtime.scheduleRebuild(reason)
    Registry.state.rebuildPending = true
    Registry.state.deferredRebuild = true
    Registry.state.rebuildReason = tostring(reason or "deferred")
    if Registry.state.rebuildScheduled then return true end

    local attached = false
    -- Attach OnFETick so cold-boot catalog auto-population runs smoothly while
    -- the player is on the Main Menu / Sandbox screen (where OnTick does not fire).
    if Events and Events.OnFETick and type(Events.OnFETick.Add) == "function" then
        local feHandler = function()
            runScheduledRebuild(true)
        end
        Registry.state.rebuildFEHandler = feHandler
        Events.OnFETick.Add(feHandler)
        attached = true
    end

    local tickBus = PsychopatzCore and PsychopatzCore.TickBus or nil
    if tickBus and type(tickBus.Subscribe) == "function" then
        Registry.state.rebuildHandler = nil
        tickBus.Subscribe(REBUILD_TICK_ID, function()
            runScheduledRebuild(false)
        end, { priority = 180 })
        attached = true
    elseif Events and Events.OnTick and type(Events.OnTick.Add) == "function" then
        local handler = function()
            runScheduledRebuild(false)
        end
        Registry.state.rebuildHandler = handler
        Events.OnTick.Add(handler)
        attached = true
    end

    if attached then
        Registry.state.rebuildScheduled = true
        return true
    end
    return false
end

function Runtime.ensureLoaded(forceRebuild)
    if forceRebuild then
        Shared.log("Info", "Forced MarketSense PZS1 catalog rebuild requested.")
        return Runtime.rebuildCache("forced")
    end

    -- O(1) steady-state fast path: only short-circuit when we have a real loaded
    -- catalog (never lock in a 0-item pending placeholder without scheduling).
    if Registry.state.loaded == true
        and type(Registry.state.catalog) == "table"
        and (tonumber(Registry.state.catalog.total) or 0) > 0
    then
        if Registry.state.appliedPricingRevision ~= currentPricingRevision() then
            Runtime.refreshCatalogPrices()
        end
        if Registry.state.rebuildPending then
            Runtime.scheduleRebuild(Registry.state.rebuildReason or "deferred")
        end
        return Registry.state.catalog
    end

    if Registry.state.rebuildPending == true and Registry.state.rebuildScheduled == true
        and type(Registry.state.catalog) == "table"
    then
        return Registry.state.catalog
    end

    local activeState = Shared.buildActiveModState()
    local expectedIntrinsicHash = Shared.buildIntrinsicConfigHash()
    local catalogData = IO.loadCatalog()
    local valid, reason = IO.validateCatalog(catalogData, activeState, expectedIntrinsicHash)
    if valid then
        Shared.debugLog("MarketSense PZS1 catalog valid; loading from " .. Registry.OUTPUT_HINT)
        local rebuilding = Registry.state.rebuildPending == true
        if not rebuilding then
            Registry.state.deferredRebuild = false
            Registry.state.stale = false
        end
        local catalog = populateCatalog(catalogData, activeState, {
            cacheOnly = true,
            stale = rebuilding,
        })
        if rebuilding then Runtime.scheduleRebuild(Registry.state.rebuildReason or "deferred") end
        return catalog
    end

    if reason == "mods" then
        local addedMods, removedMods = Shared.diffActiveMods(
            catalogData and catalogData.activeMods or {}, activeState.activeMods
        )
        local parts = {}
        if #addedMods > 0 then
            parts[#parts + 1] = "new mods found: " .. table.concat(addedMods, ", ")
        end
        if #removedMods > 0 then
            parts[#parts + 1] = "removed mods: " .. table.concat(removedMods, ", ")
        end
        local extra = #parts > 0 and (" | " .. table.concat(parts, " | ")) or ""
        Shared.log("Warn", "MarketSense catalog invalidated by active mod change; scheduling runtime rebuild." .. extra)
    else
        Shared.log("Warn", "MarketSense catalog invalidated (" .. tostring(reason) .. "); scheduling a nonblocking rebuild.")
    end

    if type(catalogData) == "table" and type(catalogData.groups) == "table" and #catalogData.groups > 0 then
        populateCatalog(catalogData, activeState, {
            cacheOnly = true,
            stale = true,
        })
    else
        Registry.state.catalog = Shared.buildEmptyCatalog(activeState, "runtime-cache-pending")
        Registry.state.loaded = false
        Registry.state.activeModsHash = activeState.activeModsHash
        Registry.state.intrinsicConfigHash = expectedIntrinsicHash
        Registry.state.appliedPricingRevision = currentPricingRevision()
        Registry.state.stale = true
    end

    Runtime.scheduleRebuild(reason or "invalid-cache")
    return Registry.state.catalog
end

return Runtime
