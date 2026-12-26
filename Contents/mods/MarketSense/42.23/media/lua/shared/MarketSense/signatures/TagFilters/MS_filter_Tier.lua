-- MS_filter_Tier.lua
-- Axis 4 (5 mutually exclusive tags): Within-Class Mechanical Capability.
-- Tier.1 (< 0.55x) | Tier.2 (0.55-0.95x) | Tier.3 (0.95-1.45x) | Tier.4 (1.45-2.20x) | Tier.5 (> 2.20x)
-- Anchored strictly to each leaf's vanilla baseline median (S / K_vanilla).
-- AutoTag assigns an initial structural estimate; Pricing Stage 2 re-anchors
-- the exact Tier.* tag from S / K_vanilla so OP mod packs scale cleanly into
-- Tier.5 without compressing vanilla items.

MarketSense = MarketSense or {}
MarketSense.Filters = MarketSense.Filters or {}
MarketSense.Filters.Tier = MarketSense.Filters.Tier or {}

local Filter = MarketSense.Filters.Tier

function Filter.tierFromRatio(ratio)
    local r = tonumber(ratio) or 1.0
    if r < 0.55 then
        return "Tier.1"
    elseif r < 0.95 then
        return "Tier.2"
    elseif r <= 1.45 then
        return "Tier.3"
    elseif r <= 2.20 then
        return "Tier.4"
    else
        return "Tier.5"
    end
end

-- Replaces all existing Tier.* tags with the exact single S / K_vanilla tier.
function Filter.applyRatioToTags(tags, ratio)
    if type(tags) ~= "table" then return nil end
    local newTag = Filter.tierFromRatio(ratio)
    local writeIdx = 0
    local replaced = false
    for i = 1, #tags do
        if string.sub(tostring(tags[i]), 1, 5) == "Tier." then
            if not replaced then
                writeIdx = writeIdx + 1
                tags[writeIdx] = newTag
                replaced = true
            end
        else
            writeIdx = writeIdx + 1
            tags[writeIdx] = tags[i]
        end
    end
    for i = writeIdx + 1, #tags do
        tags[i] = nil
    end
    if not replaced then
        tags[#tags + 1] = newTag
    end
    return newTag
end

local function hasTierTag(tags)
    for i = 1, #(tags or {}) do
        if string.sub(tostring(tags[i]), 1, 5) == "Tier." then
            return tostring(tags[i])
        end
    end
    return nil
end

local function hasTag(tags, target)
    for i = 1, #(tags or {}) do
        if tags[i] == target then return true end
    end
    return false
end

-- Structural initial estimate used when AutoTag is invoked standalone before
-- Stage 2 pricing computes exact S / K_vanilla.
local function estimateStructuralRatio(ctx, result)
    local tags = result.tags or {}
    if hasTag(tags, "Trade.Unsellable") or hasTag(tags, "Hazard.Broken") then
        return 0.35
    end
    if hasTag(tags, "Craft.Improvised") then
        return 0.50
    end
    if hasTag(tags, "Craft.Military") or hasTag(tags, "FireMode.Auto") or hasTag(tags, "Protection.Armored") then
        return 1.75
    end
    if hasTag(tags, "Trade.Novelty") then
        return 0.65
    end
    if hasTag(tags, "Trade.Luxury") or hasTag(tags, "Rarity.UltraRare") then
        return 1.60
    end
    if hasTag(tags, "Rarity.Rare") then
        return 1.30
    end
    return 1.00
end

function Filter.apply(ctx, result)
    result = result or {}
    local tags = result.tags or {}
    local existing = hasTierTag(tags)
    if existing then
        result.tier = string.sub(existing, 6)
        result.tags = tags
        return result
    end

    local ratio = estimateStructuralRatio(ctx, result)
    local tierTag = Filter.tierFromRatio(ratio)
    tags[#tags + 1] = tierTag
    result.tier = string.sub(tierTag, 6)
    result.tags = tags
    return result
end

return Filter
