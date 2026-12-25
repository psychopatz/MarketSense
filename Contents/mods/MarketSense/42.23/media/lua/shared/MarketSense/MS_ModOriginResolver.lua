-- Dynamic Mod Origin Resolver & compact catalog.mods summary builder.
-- Automatically discovers every loaded mod via Build 42 ScriptItem:getModID()
-- and getModInfoByID(modId) with zero manual mod registration.

local PC_Util = require "PsychopatzCore/Collections/PC_Util"
require "MarketSense/MS_Core"
require "MarketSense/MS_ModHints"

MarketSense = MarketSense or {}
MarketSense.ModOriginResolver = MarketSense.ModOriginResolver or {}

local Resolver = MarketSense.ModOriginResolver
local Core = MarketSense.Core

local VANILLA_ALIASES = {
    [""] = true,
    base = true,
    vanilla = true,
    ["pz-vanilla"] = true,
    projectzomboid = true,
    ["project zomboid"] = true,
}

local function trim(value)
    if value == nil then return "" end
    return (tostring(value):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function stripLeadingSlash(value)
    local text = trim(value)
    if string.sub(text, 1, 1) == "\\" then
        text = trim(string.sub(text, 2))
    end
    return text
end

local function compareNumberAsc(left, right)
    return left < right
end

local function compareModRecords(left, right)
    if left.id == "Vanilla" and right.id ~= "Vanilla" then return true end
    if right.id == "Vanilla" and left.id ~= "Vanilla" then return false end
    local lName = string.lower(tostring(left.displayName or left.id or ""))
    local rName = string.lower(tostring(right.displayName or right.id or ""))
    if lName ~= rName then return lName < rName end
    return tostring(left.id or "") < tostring(right.id or "")
end

function Resolver.isVanillaId(value)
    local normalized = stripLeadingSlash(value)
    return VANILLA_ALIASES[string.lower(normalized)] == true
end

function Resolver.normalizeModId(rawModId, moduleName)
    local cleaned = stripLeadingSlash(rawModId)
    if cleaned ~= "" then
        if VANILLA_ALIASES[string.lower(cleaned)] then
            return "Vanilla"
        end
        return cleaned
    end

    local modFallback = stripLeadingSlash(moduleName)
    if modFallback == "" or VANILLA_ALIASES[string.lower(modFallback)] then
        return "Vanilla"
    end
    return modFallback
end

function Resolver.resolveDisplayName(modId, fallbackName)
    local id = Resolver.normalizeModId(modId, nil)
    if id == "Vanilla" then
        return "Project Zomboid (Vanilla)"
    end

    local hints = MarketSense.GetModHints and MarketSense.GetModHints(id) or nil
    if type(hints) == "table" and type(hints.displayName) == "string" and hints.displayName ~= "" then
        return hints.displayName
    end

    if type(getModInfoByID) == "function" then
        local info = getModInfoByID(id)
        if info == nil then
            info = getModInfoByID("\\" .. id)
        end
        if info ~= nil then
            local name = Core.safeString(info, { "getName", "getId" }, "")
            name = trim(name)
            if name ~= "" then
                return name
            end
        end
    end

    local fb = trim(fallbackName)
    if fb ~= "" and string.lower(fb) ~= "unknown" then
        return fb
    end
    return id
end

function Resolver.resolveFromScriptItem(scriptItem, moduleName)
    local rawModId = Core.safeString(scriptItem, { "getModID", "getModId", "getSourceMod" }, "")
    local rawModName = Core.safeString(scriptItem, { "getModName" }, "")
    local modId = Resolver.normalizeModId(rawModId, moduleName)
    local displayName = Resolver.resolveDisplayName(modId, rawModName)
    return modId, displayName
end

function Resolver.resolveFromContext(ctx)
    if type(ctx) ~= "table" then
        return "Vanilla", "Project Zomboid (Vanilla)"
    end
    local modId = Resolver.normalizeModId(ctx.sourceModId, ctx.moduleName)
    local displayName = Resolver.resolveDisplayName(modId, ctx.sourceModName)
    return modId, displayName
end

local function hasTag(tags, target)
    if type(tags) ~= "table" then return false end
    for i = 1, #tags do
        if tags[i] == target then return true end
    end
    return false
end

local function hasAnyDiagnosticFlag(entry)
    if type(entry) ~= "table" then return false end
    local flags = entry.diagnosticFlags or entry.flags
    if type(flags) == "table" then
        for _ in pairs(flags) do
            return true
        end
    end
    if entry.saturated == true or entry.craftExploit == true or entry.lowConfidence == true then
        return true
    end
    return false
end

function Resolver.buildModSummaryTable(itemsMap)
    local accum = {}

    for fullType, entry in pairs(itemsMap or {}) do
        if type(entry) == "table" then
            local modId = Resolver.normalizeModId(entry.origin or entry.sourceModId, entry.moduleName)
            local displayName = Resolver.resolveDisplayName(modId, entry.sourceModName)
            local bucket = accum[modId]
            if not bucket then
                bucket = {
                    id = modId,
                    displayName = displayName,
                    moduleSet = {},
                    itemCount = 0,
                    obtainableCount = 0,
                    improvisedCount = 0,
                    noveltyCount = 0,
                    flaggedCount = 0,
                    prices = {},
                    categoryCounts = {},
                }
                accum[modId] = bucket
            end

            bucket.itemCount = bucket.itemCount + 1
            local modName = trim(entry.moduleName)
            if modName == "" then
                local dotPos = string.find(tostring(fullType or ""), ".", 1, true)
                if dotPos and dotPos > 1 then
                    modName = string.sub(tostring(fullType), 1, dotPos - 1)
                end
            end
            if modName ~= "" then
                bucket.moduleSet[modName] = true
            end

            local avail = entry.availability
            local status = type(avail) == "table" and tostring(avail.status or "obtainable") or "obtainable"
            if status == "obtainable" or status == "cached" or status == "stale_cache" then
                bucket.obtainableCount = bucket.obtainableCount + 1
            end

            local tags = entry.tags
            if hasTag(tags, "Craft.Improvised") then
                bucket.improvisedCount = bucket.improvisedCount + 1
            end
            if hasTag(tags, "Trade.Novelty") then
                bucket.noveltyCount = bucket.noveltyCount + 1
            end
            if hasAnyDiagnosticFlag(entry) then
                bucket.flaggedCount = bucket.flaggedCount + 1
            end

            local price = tonumber(entry.price)
            if price == nil then
                price = tonumber(entry.intrinsicScore or entry.basePrice)
            end
            if price ~= nil and price > 0 then
                bucket.prices[#bucket.prices + 1] = price
            end

            local cat = tostring(entry.category or "Misc")
            bucket.categoryCounts[cat] = (bucket.categoryCounts[cat] or 0) + 1
        end
    end

    local result = {}
    for modId, bucket in pairs(accum) do
        local modules = {}
        for modName in pairs(bucket.moduleSet) do
            modules[#modules + 1] = modName
        end
        PC_Util.sort(modules, PC_Util.compareStringAsc)

        local minPrice, medianPrice, maxPrice = 0, 0, 0
        if #bucket.prices > 0 then
            PC_Util.sort(bucket.prices, compareNumberAsc)
            minPrice = bucket.prices[1]
            maxPrice = bucket.prices[#bucket.prices]
            local mid = math.floor(#bucket.prices / 2)
            if (#bucket.prices % 2) == 1 then
                medianPrice = bucket.prices[mid + 1]
            else
                medianPrice = (bucket.prices[mid] + bucket.prices[mid + 1]) / 2.0
            end
        end

        result[modId] = {
            id = bucket.id,
            displayName = bucket.displayName,
            modules = modules,
            itemCount = bucket.itemCount,
            obtainableCount = bucket.obtainableCount,
            improvisedCount = bucket.improvisedCount,
            noveltyCount = bucket.noveltyCount,
            flaggedCount = bucket.flaggedCount,
            minPrice = minPrice,
            medianPrice = medianPrice,
            maxPrice = maxPrice,
            categoryCounts = bucket.categoryCounts,
        }
    end

    return result
end

function Resolver.sortedModList(modsMap)
    local list = {}
    for _, record in pairs(modsMap or {}) do
        if type(record) == "table" and record.id then
            list[#list + 1] = record
        end
    end
    PC_Util.sort(list, compareModRecords)
    return list
end

return Resolver
