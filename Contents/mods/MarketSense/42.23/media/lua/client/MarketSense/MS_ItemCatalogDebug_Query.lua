-- MarketSense Origin dropdown, composable search tokens, per-mod health strip,
-- and readable math-trail formatter shared by ItemCatalogDebugWindow and EconomyStudio Tab 4.

local PC_Util = require "PsychopatzCore/Collections/PC_Util"
local ModOriginResolver = require "MarketSense/MS_ModOriginResolver"

local Query = {}

local TOKEN_PREFIXES = {
    origin = true,
    craft = true,
    trade = true,
    tier = true,
    rarity = true,
    role = true,
    theme = true,
    model = true,
    flag = true,
}

local function lower(value)
    return string.lower(tostring(value or ""))
end

local function compareNumberAsc(left, right)
    return left < right
end

local function compareModOriginOptions(left, right)
    local lName = lower(left.displayName or left.value)
    local rName = lower(right.displayName or right.value)
    if lName ~= rName then return lName < rName end
    return tostring(left.value or "") < tostring(right.value or "")
end

local function rowOriginId(row)
    if type(row) ~= "table" then return "Vanilla" end
    return ModOriginResolver.normalizeModId(row.origin or row.sourceModId, row.moduleName)
end

local function rowOriginDisplayName(row)
    local id = rowOriginId(row)
    return ModOriginResolver.resolveDisplayName(id, row and row.sourceModName or nil)
end

local function hasTagPrefixMatch(row, prefix, valueLower)
    local tags = row and (row.tags or row.expandedTags) or {}
    local pLen = #prefix
    for i = 1, #tags do
        local tag = tostring(tags[i] or "")
        if string.sub(tag, 1, pLen) == prefix then
            local suffix = lower(string.sub(tag, pLen + 1))
            if suffix == valueLower or string.find(suffix, valueLower, 1, true) ~= nil then
                return true
            end
        end
    end
    return false
end

local function hasExactTag(row, exactTag)
    local tags = row and (row.tags or row.expandedTags) or {}
    for i = 1, #tags do
        if tags[i] == exactTag then return true end
    end
    return false
end

local function hasFlag(row, flagName)
    local f = lower(flagName)
    local flags = row and (row.diagnosticFlags or row.flags) or nil
    if type(flags) == "table" and flags[f] == true then
        return true
    end
    if f == "saturated" then
        return row and row.saturated == true or false
    elseif f == "craft_exploit" then
        return row and row.craftExploit == true or false
    elseif f == "low_conf" then
        local conf = tonumber(row and row.confidence)
        return (row and row.lowConfidence == true) or (conf ~= nil and conf < 0.5)
    end
    return false
end

local function isAnyFlagged(row)
    return hasFlag(row, "saturated")
        or hasFlag(row, "craft_exploit")
        or hasFlag(row, "low_conf")
end

local function detectModWarning(count, flagged, novelty, clothingCount, nonWeaponCount, medianPrice)
    if flagged > 0 then
        return string.format("%d flagged", flagged)
    end
    if count >= 10 and clothingCount >= (count * 0.5) and (novelty / count) > 0.40 then
        return string.format("high novelty %d%%", math.floor((novelty * 100 / count) + 0.5))
    end
    if count >= 5 and nonWeaponCount >= (count * 0.7) and medianPrice > 400 then
        return string.format("high median $%d", math.floor(medianPrice + 0.5))
    end
    return nil
end

function Query.buildOriginOptions(items)
    local total = 0
    local vanillaCount = 0
    local moddedCount = 0
    local modBuckets = {}

    for i = 1, #(items or {}) do
        local row = items[i]
        if type(row) == "table" then
            total = total + 1
            local id = rowOriginId(row)
            if id == "Vanilla" then
                vanillaCount = vanillaCount + 1
            else
                moddedCount = moddedCount + 1
                local bucket = modBuckets[id]
                if not bucket then
                    bucket = {
                        key = "mod:" .. lower(id),
                        kind = "mod",
                        value = id,
                        displayName = rowOriginDisplayName(row),
                        count = 0,
                        flagged = 0,
                        novelty = 0,
                        clothing = 0,
                        nonWeapon = 0,
                        prices = {},
                    }
                    modBuckets[id] = bucket
                end
                bucket.count = bucket.count + 1
                if isAnyFlagged(row) then bucket.flagged = bucket.flagged + 1 end
                if hasExactTag(row, "Trade.Novelty") then bucket.novelty = bucket.novelty + 1 end
                local cat = tostring(row.category or "")
                if cat == "Clothing" then bucket.clothing = bucket.clothing + 1 end
                if cat ~= "Weapon" then bucket.nonWeapon = bucket.nonWeapon + 1 end
                local p = tonumber(row.price)
                if p and p > 0 then bucket.prices[#bucket.prices + 1] = p end
            end
        end
    end

    local modList = {}
    for _, bucket in pairs(modBuckets) do
        local medP = 0
        if #bucket.prices > 0 then
            PC_Util.sort(bucket.prices, compareNumberAsc)
            local mid = math.floor(#bucket.prices / 2)
            medP = (#bucket.prices % 2 == 1) and bucket.prices[mid + 1]
                or ((bucket.prices[mid] + bucket.prices[mid + 1]) / 2.0)
        end
        bucket.warning = detectModWarning(
            bucket.count, bucket.flagged, bucket.novelty,
            bucket.clothing, bucket.nonWeapon, medP
        )
        local prefix = bucket.warning and "[!] " or ""
        bucket.label = string.format("%sOrigin: %s (%d)", prefix, tostring(bucket.displayName), bucket.count)
        bucket.prices = nil
        modList[#modList + 1] = bucket
    end
    PC_Util.sort(modList, compareModOriginOptions)

    local options = {
        {
            key = "all",
            kind = "all",
            value = "",
            displayName = "All",
            count = total,
            label = string.format("Origin: All (%d)", total),
        },
        {
            key = "vanilla",
            kind = "vanilla",
            value = "Vanilla",
            displayName = "Vanilla",
            count = vanillaCount,
            label = string.format("Origin: Vanilla (%d)", vanillaCount),
        },
        {
            key = "modded",
            kind = "modded",
            value = "",
            displayName = "All Modded",
            count = moddedCount,
            label = string.format("Origin: All Modded (%d)", moddedCount),
        },
    }
    for i = 1, #modList do
        options[#options + 1] = modList[i]
    end
    return options
end

function Query.matchesOriginSelection(row, selection)
    if type(selection) ~= "table" or selection.kind == nil or selection.kind == "all" then
        return true
    end
    local id = rowOriginId(row)
    if selection.kind == "vanilla" then
        return id == "Vanilla"
    elseif selection.kind == "modded" then
        return id ~= "Vanilla"
    elseif selection.kind == "mod" then
        return lower(id) == lower(selection.value)
    end
    return true
end

function Query.parseSearchQuery(rawQuery)
    local text = tostring(rawQuery or "")
    local parsed = {
        tokens = {},
        terms = {},
        originToken = nil,
    }
    for part in string.gmatch(text, "%S+") do
        local colon = string.find(part, ":", 1, true)
        if colon and colon > 1 and colon < #part then
            local key = lower(string.sub(part, 1, colon - 1))
            local val = lower(string.sub(part, colon + 1))
            if TOKEN_PREFIXES[key] and val ~= "" then
                parsed.tokens[#parsed.tokens + 1] = { key = key, value = val }
                if key == "origin" then
                    parsed.originToken = val
                end
            else
                parsed.terms[#parsed.terms + 1] = lower(part)
            end
        else
            parsed.terms[#parsed.terms + 1] = lower(part)
        end
    end
    return parsed
end

local function matchesToken(row, token)
    local k = token.key
    local v = token.value
    if k == "origin" then
        local id = rowOriginId(row)
        if v == "vanilla" then return id == "Vanilla" end
        if v == "modded" then return id ~= "Vanilla" end
        local idL = lower(id)
        local nameL = lower(rowOriginDisplayName(row))
        local modL = lower(row and row.moduleName or "")
        return string.find(idL, v, 1, true) ~= nil
            or string.find(nameL, v, 1, true) ~= nil
            or string.find(modL, v, 1, true) ~= nil
    elseif k == "craft" then
        return hasTagPrefixMatch(row, "Craft.", v)
    elseif k == "trade" then
        return hasTagPrefixMatch(row, "Trade.", v)
    elseif k == "tier" then
        return hasTagPrefixMatch(row, "Tier.", v)
    elseif k == "rarity" then
        return hasTagPrefixMatch(row, "Rarity.", v)
    elseif k == "role" then
        return hasTagPrefixMatch(row, "Role.", v)
    elseif k == "theme" then
        return hasTagPrefixMatch(row, "Theme.", v)
    elseif k == "model" then
        local model = lower(row and (row.pricingModel
            or (row.priceHeuristic and row.priceHeuristic.model)) or "")
        return model ~= "" and string.find(model, v, 1, true) ~= nil
    elseif k == "flag" then
        return hasFlag(row, v)
    end
    return true
end

function Query.matchesSearchQuery(row, parsedQuery, searchText)
    if type(parsedQuery) ~= "table" then return true end
    local tokens = parsedQuery.tokens or {}
    for i = 1, #tokens do
        if not matchesToken(row, tokens[i]) then
            return false
        end
    end
    local terms = parsedQuery.terms or {}
    if #terms > 0 then
        local hay = lower(searchText or "")
        for i = 1, #terms do
            if string.find(hay, terms[i], 1, true) == nil then
                return false
            end
        end
    end
    return true
end

function Query.buildModHealthStrip(rows, originSelection, parsedQuery)
    local activeLabel = nil
    if type(originSelection) == "table" and originSelection.kind and originSelection.kind ~= "all" then
        activeLabel = originSelection.displayName or originSelection.value or originSelection.kind
    elseif type(parsedQuery) == "table" and parsedQuery.originToken then
        activeLabel = parsedQuery.originToken
    end
    if not activeLabel then return nil end

    local count = #(rows or {})
    if count == 0 then
        return string.format("Origin: %s | items=0", tostring(activeLabel))
    end

    local obtainable = 0
    local improvised = 0
    local novelty = 0
    local flagged = 0
    local prices = {}
    local clothingCount = 0
    local nonWeaponCount = 0
    for i = 1, count do
        local r = rows[i]
        local avail = r.availability
        local status = type(avail) == "table" and tostring(avail.status or "obtainable") or "obtainable"
        if status == "obtainable" or status == "cached" or status == "stale_cache" then
            obtainable = obtainable + 1
        end
        if hasExactTag(r, "Craft.Improvised") then improvised = improvised + 1 end
        if hasExactTag(r, "Trade.Novelty") then novelty = novelty + 1 end
        if isAnyFlagged(r) then flagged = flagged + 1 end
        local cat = tostring(r.category or "")
        if cat == "Clothing" then clothingCount = clothingCount + 1 end
        if cat ~= "Weapon" then nonWeaponCount = nonWeaponCount + 1 end
        local p = tonumber(r.price)
        if p and p > 0 then
            prices[#prices + 1] = p
        end
    end

    local minP, medP, maxP = 0, 0, 0
    if #prices > 0 then
        PC_Util.sort(prices, compareNumberAsc)
        minP = prices[1]
        maxP = prices[#prices]
        local mid = math.floor(#prices / 2)
        if (#prices % 2) == 1 then
            medP = prices[mid + 1]
        else
            medP = (prices[mid] + prices[mid + 1]) / 2.0
        end
    end

    local warn = detectModWarning(count, flagged, novelty, clothingCount, nonWeaponCount, medP)
    local warnSuffix = warn and (" | [! " .. warn .. "]") or ""

    return string.format(
        "Origin: %s | items=%d | obt=%d%% | imp=%d%% | nov=%d%% | $%d / $%d / $%d | flagged=%d%s",
        tostring(activeLabel),
        count,
        math.floor((obtainable * 100 / count) + 0.5),
        math.floor((improvised * 100 / count) + 0.5),
        math.floor((novelty * 100 / count) + 0.5),
        math.floor(minP + 0.5),
        math.floor(medP + 0.5),
        math.floor(maxP + 0.5),
        flagged,
        warnSuffix
    )
end

function Query.buildMathTrail(row, details)
    row = row or {}
    details = details or {}
    local heuristic = details.priceHeuristic or {}
    local market = details.marketPricing or {}
    local leaf = tostring(details.leaf or row.leaf or details.primary or row.primary or "General")
    local band = heuristic.leafBand or heuristic.categoryBand or {}
    local floorV = tonumber(band.min) or 0
    local ceilV = tonumber(band.max) or 0
    local scoreS = tonumber(heuristic.score or details.rawScore or row.rawScore or 0) or 0
    local kVanilla = tonumber(heuristic.kVanilla or band.response or 0) or 0
    local baseVal = tonumber(heuristic.basePrice or details.intrinsicScore or row.intrinsicScore or 0) or 0
    local craftMult = tonumber(heuristic.craftMultiplier) or 1.0
    local rarityMult = tonumber(heuristic.rarityMultiplier) or 1.0
    local policyMult = tonumber(market.policyMultiplier or market.globalMultiplier) or 1.0
    local finalPrice = math.floor((tonumber(details.price or row.price) or 0) + 0.5)

    local trail = string.format(
        "leaf=%s [$%g..$%g] | S=%.2f/K=%.2f -> $%.1f x Craft(%.2f) x Rarity(%.2f) x Policy(%.2f) = $%d",
        leaf, floorV, ceilV, scoreS, kVanilla, baseVal, craftMult, rarityMult, policyMult, finalPrice
    )

    local craftIn = tonumber(heuristic.craftInputCost)
    if craftIn and craftIn > 0 then
        trail = trail .. string.format(" | craftInputs=$%.0f", craftIn)
    end

    local tradeTags = {}
    local tags = details.tags or row.tags or {}
    for i = 1, #tags do
        local t = tostring(tags[i] or "")
        if string.sub(t, 1, 6) == "Trade." then
            tradeTags[#tradeTags + 1] = string.sub(t, 7)
        end
    end
    if #tradeTags > 0 then
        trail = trail .. " | trade=" .. table.concat(tradeTags, ",")
    end

    return trail
end

return Query
