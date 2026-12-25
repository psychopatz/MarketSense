-- MS_filter_Rarity.lua
-- Axis 2 (4 mutually exclusive tags): Pure Scarcity.
-- Rarity.Common | Rarity.Uncommon | Rarity.Rare | Rarity.UltraRare
-- Blended normalized loot-table room exclusivity + within-leaf mechanical
-- capability fallback (prevents the "all firearms are Rarity.Common" collapse
-- and ensures Lua-spawned Workshop mods without static loot tables still
-- receive accurate rarity). Zero hardcoded item IDs.

require "MarketSense/MS_ItemAvailability"

MarketSense = MarketSense or {}
MarketSense.Filters = MarketSense.Filters or {}
MarketSense.Filters.Rarity = MarketSense.Filters.Rarity or {}

local Filter = MarketSense.Filters.Rarity
local Availability = MarketSense.ItemAvailability

local EXCLUSIVE_LOOT_ROOMS = {
    armystorage = true, armyhangar = true, armybase = true, armysurplus = true,
    policestorage = true, policelockers = true, gunstore = true,
    gunstorecounter = true, gunstoredisplaycase = true, pawnshopguns = true,
    medicalstorage = true, pharmacystorage = true, hospital = true,
    jewelrystore = true, bank = true, vault = true, security = true,
    hunting = true, firestation = true,
}

local ULTRARARE_NEEDLES = {
    "katana", "generator", "sledgehammer", "chainsaw", "c4", "minigun",
    "rpg", "bazooka", "50bmg", "barrett", "nightvision", "nvg", "diamond",
    "platinum", "antibiotic", "defib", "artifact", "legendary",
}

local RARE_NEEDLES = {
    "machete", "m16", "m14", "ak47", "mp5", "sniper", "assault", "tactical",
    "military", "kevlar", "bulletproof", "ballistic", "blowtorch", "welding",
    "anvil", "gold", "emerald", "ruby", "sapphire", "antique", "surgical",
    "suture", "firstaidkit", "traumakit", "suppressor", "silencer", "acog",
    "holosight", "hitech", "hamradio", "solarpanel",
}

local UNCOMMON_NEEDLES = {
    "pistol", "revolver", "shotgun", "rifle", "carbine", "magnum", "smg",
    "backpack", "duffel", "alice", "radio", "walkie", "transceiver",
    "flashlight", "crowbar", "axe", "saw", "wrench", "jack", "battery",
    "propane", "gascan", "jerrycan", "silver", "watch", "whiskey", "bourbon",
    "wine", "cigar", "splint", "painkillers", "disinfectant", "helmet",
}

local FALLBACK_FIELDS = {
    { name = "fullType", key = "fullLower" },
    { name = "itemId", key = "idLower" },
    { name = "displayName", key = "displayNameLower" },
    { name = "itemType", key = "itemTypeLower" },
}

local RARITY_RANK = {
    Common = 1,
    Uncommon = 2,
    Rare = 3,
    UltraRare = 4,
}

local RANK_TO_RARITY = {
    [1] = "Common",
    [2] = "Uncommon",
    [3] = "Rare",
    [4] = "UltraRare",
}

local function matchTerm(text, term)
    text = string.lower(tostring(text or ""))
    term = string.lower(tostring(term or ""))
    local start = string.find(text, term, 1, true)
    while start do
        local before = start > 1 and string.sub(text, start - 1, start - 1) or ""
        local after = string.sub(text, start + #term, start + #term)
        local beforeOk = start == 1 or string.match(before, "[^a-z]") ~= nil
        local afterOk = after == "" or string.match(after, "[^a-z]") ~= nil
        if beforeOk and (afterOk or #term >= 6) then
            return true
        end
        start = string.find(text, term, start + 1, true)
    end
    return false
end

local function ctxContainsAny(ctx, needles)
    for _, field in ipairs(FALLBACK_FIELDS) do
        local text = ctx and ctx[field.key] or ""
        for _, needle in ipairs(needles or {}) do
            if matchTerm(text, needle) then
                return true, field.name, needle
            end
        end
    end
    return false, nil, nil
end

local function hasTag(tags, target)
    for i = 1, #(tags or {}) do
        if tags[i] == target then return true end
    end
    return false
end

local function hasRarityTag(tags)
    for i = 1, #(tags or {}) do
        local t = tostring(tags[i])
        if string.sub(t, 1, 7) == "Rarity." then
            if t == "Rarity.Legendary" then
                tags[i] = "Rarity.UltraRare"
                return "Rarity.UltraRare"
            end
            return t
        end
    end
    return nil
end

local function setEvidence(result, evidence)
    result.details = result.details or {}
    result.details.rarityEvidence = evidence
end

local function normalizeRarityName(name)
    local n = tostring(name or "Common")
    if n == "Legendary" then return "UltraRare" end
    if RARITY_RANK[n] then return n end
    return "Common"
end

local function lootEvidence(ctx)
    if not Availability or type(Availability.get) ~= "function" then return nil end
    if type(Availability.state) == "table" and Availability.state.built ~= true then
        return nil
    end
    return Availability.get(ctx and ctx.fullType)
end

local function roomExclusivityRank(availability)
    local refs = type(availability) == "table" and availability.references or nil
    if type(refs) ~= "table" or #refs == 0 then return 0 end
    local total = 0
    local excl = 0
    for i = 1, #refs do
        local ref = string.lower(tostring(refs[i] or ""))
        if ref ~= "" then
            total = total + 1
            for room in pairs(EXCLUSIVE_LOOT_ROOMS) do
                if string.find(ref, room, 1, true) then
                    excl = excl + 1
                    break
                end
            end
        end
    end
    if total == 0 then return 0 end
    local ratio = excl / total
    if ratio >= 0.85 and total <= 4 then return 4 end
    if ratio >= 0.70 then return 3 end
    if ratio >= 0.40 then return 2 end
    return 1
end

local function mechanicalCapabilityRank(ctx, result)
    local tags = result.tags or {}
    local cat = tostring(result.category or "Misc")
    local prim = tostring(result.primary or "")

    -- Military / select-fire firearms / heavy ballistic armor -> Rare or UltraRare
    if hasTag(tags, "FireMode.Auto") then
        return 4, "firemode_auto"
    end
    if hasTag(tags, "Craft.Military") then
        if cat == "Weapon" or hasTag(tags, "Protection.Armored") then
            return 3, "military_combat"
        end
        return 2, "military_gear"
    end
    if hasTag(tags, "FireMode.SemiAuto") and string.find(prim, "Rifle", 1, true) then
        return 3, "semiauto_rifle"
    end
    if hasTag(tags, "FireMode.SemiAuto") or hasTag(tags, "FireMode.Manual") or hasTag(tags, "FireMode.Single") then
        if hasTag(tags, "Craft.Improvised") then
            return 2, "improvised_firearm"
        end
        local maxDmg = tonumber(ctx and ctx.maxDamage) or 0
        local maxRange = tonumber(ctx and ctx.maxRange) or 0
        if maxDmg >= 2.2 or maxRange >= 18 then
            return 3, "high_ballistics_firearm"
        end
        return 2, "standard_firearm"
    end
    if hasTag(tags, "Protection.Armored") then
        return 3, "armored_clothing"
    end
    if cat == "Weapon" and not hasTag(tags, "Craft.Improvised") then
        local maxDmg = tonumber(ctx and ctx.maxDamage) or 0
        if maxDmg >= 3.5 then return 4, "elite_melee" end
        if maxDmg >= 2.2 then return 3, "heavy_melee" end
        if maxDmg >= 1.3 then return 2, "mid_melee" end
    end
    if cat == "Container" then
        local cap = tonumber(ctx and ctx.capacity) or 0
        local wr = tonumber(ctx and ctx.weightReduction) or 0
        if cap >= 26 and wr >= 80 then return 3, "elite_pack" end
        if cap >= 18 and wr >= 65 then return 2, "tactical_pack" end
    end
    if hasTag(tags, "Trade.Luxury") then
        return 3, "luxury_item"
    end

    local matched, _, term = ctxContainsAny(ctx, ULTRARARE_NEEDLES)
    if matched then return 4, "cue:" .. tostring(term) end
    matched, _, term = ctxContainsAny(ctx, RARE_NEEDLES)
    if matched then return 3, "cue:" .. tostring(term) end
    matched, _, term = ctxContainsAny(ctx, UNCOMMON_NEEDLES)
    if matched then return 2, "cue:" .. tostring(term) end
    return 1, "baseline"
end

function Filter.apply(ctx, result)
    result = result or {}
    local tags = result.tags or {}
    local explicit = hasRarityTag(tags)
    if explicit then
        setEvidence(result, {
            status = "explicit",
            rarity = string.sub(explicit, 8),
            source = "explicit_tag",
            confidence = 1.0,
        })
        result.rarity = string.sub(explicit, 8)
        result.tags = tags
        return result
    end

    -- Improvised / unsellable / degraded-state items never inflate to Rare/UltraRare.
    if hasTag(tags, "Trade.Unsellable") then
        tags[#tags + 1] = "Rarity.Common"
        result.rarity = "Common"
        setEvidence(result, { status = "structural", rarity = "Common", source = "unsellable_cap", confidence = 0.90 })
        result.tags = tags
        return result
    end

    local idL = tostring(ctx and ctx.idLower or "")
    local isDegradedState = string.find(idL, "open", 1, true) ~= nil
        and (string.find(idL, "canned", 1, true) ~= nil or string.find(idL, "wine", 1, true) ~= nil or string.find(idL, "can", 1, true) ~= nil)
        or string.find(idL, "melted", 1, true) ~= nil
        or string.find(idL, "dirty", 1, true) ~= nil
        or string.find(idL, "_empty", 1, true) ~= nil
        or string.find(idL, "empty$", 1) ~= nil
    if isDegradedState then
        tags[#tags + 1] = "Rarity.Common"
        result.rarity = "Common"
        setEvidence(result, { status = "structural", rarity = "Common", source = "degraded_state_cap", confidence = 0.85 })
        result.tags = tags
        return result
    end

    local availability = lootEvidence(ctx)
    local loot = availability and availability.rarityEvidence or nil
    local capRank, capSource = mechanicalCapabilityRank(ctx, result)

    if loot and loot.status == "observed" and loot.rarity then
        local lootName = normalizeRarityName(loot.rarity)
        local lootRank = RARITY_RANK[lootName] or 1
        local exclRank = roomExclusivityRank(availability)

        -- Blend normalized loot rarity with room exclusivity and mechanical floor
        -- (permanently fixes firearms/armor/elite gear collapsing to Common).
        local finalRank = math.max(lootRank, exclRank)
        if capRank >= 3 and finalRank < capRank then
            finalRank = capRank
        elseif capRank == 2 and finalRank < 2 and (
            hasTag(tags, "FireMode.Single") or hasTag(tags, "FireMode.Manual")
            or hasTag(tags, "FireMode.SemiAuto") or hasTag(tags, "FireMode.Auto")
            or hasTag(tags, "Craft.Military") or hasTag(tags, "Trade.Luxury")
        ) then
            finalRank = 2
        end
        if hasTag(tags, "Craft.Improvised") and finalRank > 2 then
            finalRank = 2
        end

        local finalRarity = RANK_TO_RARITY[finalRank] or "Common"
        tags[#tags + 1] = "Rarity." .. finalRarity
        result.rarity = finalRarity
        setEvidence(result, {
            status = "observed",
            rarity = finalRarity,
            lootRarity = lootName,
            roomExclusivityRank = exclRank,
            capabilityRank = capRank,
            capabilitySource = capSource,
            source = loot.source or availability.raritySource or "loot_blended",
            confidence = tonumber(loot.confidence) or tonumber(availability.rarityConfidence) or 0.75,
            sourceCount = loot.sourceCount,
            entryCount = loot.entryCount,
            weightedEntryCount = loot.weightedEntryCount,
            weightSum = loot.weightSum,
            averageRelativeWeight = loot.averageRelativeWeight,
            references = loot.references or availability.references,
        })
        result.tags = tags
        return result
    end

    -- Safety net for Lua-spawned Workshop mods without static loot-table entries:
    if hasTag(tags, "Craft.Improvised") and capRank > 2 then
        capRank = 2
    end
    local fallbackRarity = RANK_TO_RARITY[capRank] or "Common"
    tags[#tags + 1] = "Rarity." .. fallbackRarity
    result.rarity = fallbackRarity
    setEvidence(result, {
        status = capRank > 1 and "capability_fallback" or "not_detected",
        rarity = fallbackRarity,
        source = capSource,
        confidence = capRank > 1 and 0.65 or 0.35,
    })
    result.tags = tags
    return result
end

return Filter
