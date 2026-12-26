-- MS_filter_Facets.lua
-- Axis 7 (10 domain-scoped mechanical & safety facets):
-- Firearm Action (exclusive on firearms): FireMode.Single | FireMode.Manual | FireMode.SemiAuto | FireMode.Auto
-- Firearm Feed (exclusive on firearms):   Feed.Internal | Feed.DetachableMag
-- Clothing Defense:                       Protection.Light | Protection.Armored
-- Safety Quarantine:                      Hazard.Explosive | Hazard.Broken

require "MarketSense/MS_TagEvidence"

MarketSense = MarketSense or {}
MarketSense.Filters = MarketSense.Filters or {}
MarketSense.Filters.Facets = MarketSense.Filters.Facets or {}

local Filter = MarketSense.Filters.Facets
local TagEvidence = MarketSense.TagEvidence

local AUTO_NEEDLES = {
    "assault", "m16", "ak47", "ak74", "mp5", "uzi", "smg", "submachine",
    "machinegun", "lmg", "minigun", "fullauto", "selectfire", "automatic",
    "carbine_auto", "p90", "mp7", "m249", "m60", "scar", "famas", "aug",
    "vector", "thompson", "mac10", "skorpion",
}

local MANUAL_NEEDLES = {
    "revolver", "bolt", "pump", "lever", "doublebarrel", "coachgun",
    "shotgun", "msr", "varmint", "huntingrifle", "sniper_bolt", "remington700",
    "winchester", "mossberg", "js2000", "m36", "m625", "magnum", "pyth",
    "singleaction", "repeater",
}

local SINGLE_NEEDLES = {
    "singleshot", "breech", "muzzle", "flintlock", "musket", "derringer",
    "zipgun", "pipeshotgun", "flaregun", "crossbow", "handcannon",
}

local SEMIAUTO_NEEDLES = {
    "semiauto", "pistol", "m9", "m1911", "glock", "deagle", "m14", "m1a",
    "js14", "mini14", "ar15", "sks", "garand", "benelli", "spas", "saiga",
    "9mm", "45acp", "beretta", "sig", "hk", "colt1911",
}

local EXPLOSIVE_NEEDLES = {
    "grenade", "pipebomb", "molotov", "aerosolbomb", "flamebomb", "smokebomb",
    "dynamite", "landmine", "claymore", "explosive", "firework", "mortarshell",
    "bazooka", "rocketlauncher", "detonator", "flashbang",
}

local WORD_EXPLOSIVE_NEEDLES = {
    "c4", "tnt", "rpg",
}

local BROKEN_NEEDLES = {
    "broken", "shattered", "ruined", "destroyed", "rustedthrough", "smashed",
    "crackedglass", "brokenglass",
}

local ARMOR_NEEDLES = {
    "bulletproof", "kevlar", "ballistic", "riothelmet", "platecarrier", "flak",
    "militaryhelmet", "vest_bullet", "bodyarmour", "chainmail", "cuirass_metal",
    "cuirass_coatofplates", "fullmetal", "metalarmour", "metalhelmet",
    "tacticalvest", "hat_swat", "hat_army",
}

local function matchesWordToken(text, word)
    local s = string.find(text, word, 1, true)
    while s do
        local before = s > 1 and string.sub(text, s - 1, s - 1) or ""
        local after = string.sub(text, s + #word, s + #word)
        local beforeOk = before == "" or string.match(before, "[^a-z]") ~= nil
        local afterOk = after == "" or string.match(after, "[^a-z]") ~= nil
        if beforeOk and afterOk then
            return true
        end
        s = string.find(text, word, s + 1, true)
    end
    return false
end

local function matchesWordAny(ctx, words)
    if not ctx then return false end
    local tok = type(ctx.tokens) == "table" and ctx.tokens or nil
    if tok then
        for i = 1, #words do
            if tok[words[i]] == true then return true end
        end
        return false
    end
    local idL = tostring(ctx.idLower or "")
    local nameL = tostring(ctx.displayNameLower or "")
    for i = 1, #words do
        local w = words[i]
        if matchesWordToken(idL, w) or matchesWordToken(nameL, w) then
            return true
        end
    end
    return false
end

local function hasTag(tags, target)
    for i = 1, #(tags or {}) do
        if tags[i] == target then return true end
    end
    return false
end

local function addUnique(tags, tag)
    if not hasTag(tags, tag) then
        tags[#tags + 1] = tag
    end
end

local function textMatchesAny(ctx, needles)
    if not ctx then return false end
    local idL = tostring(ctx.idLower or "")
    local nameL = tostring(ctx.displayNameLower or "")
    for i = 1, #needles do
        local n = needles[i]
        if string.find(idL, n, 1, true) or string.find(nameL, n, 1, true) then
            return true
        end
    end
    return false
end

local function isFirearm(ctx, result)
    local prim = tostring(result and result.primary or "")
    if string.find(prim, "Ammo", 1, true) ~= nil or prim == "WeaponPart" then
        return false
    end
    if string.find(prim, "Firearm", 1, true) ~= nil then return true end
    local we = result and result.details and result.details.weaponEvidence or nil
    if we and we.mechanicalClass == "Firearm" then return true end
    if ctx and (TagEvidence.has(ctx, "firearm") or ctx.isRanged == true or ctx.isAimedFirearm == true) then
        return true
    end
    return false
end

function Filter.apply(ctx, result)
    result = result or {}
    local tags = result.tags or {}
    local cat = tostring(result.category or "Misc")

    -- 1. Firearm Action & Feed facets
    if isFirearm(ctx, result) then
        local magType = tostring(ctx and ctx.magazineType or "")
        local hasMag = magType ~= ""
        if textMatchesAny(ctx, AUTO_NEEDLES) or TagEvidence.has(ctx, "fullauto") then
            addUnique(tags, "FireMode.Auto")
        elseif textMatchesAny(ctx, SINGLE_NEEDLES) then
            addUnique(tags, "FireMode.Single")
        elseif textMatchesAny(ctx, MANUAL_NEEDLES) and not textMatchesAny(ctx, SEMIAUTO_NEEDLES) then
            addUnique(tags, "FireMode.Manual")
        elseif hasMag or textMatchesAny(ctx, SEMIAUTO_NEEDLES) then
            addUnique(tags, "FireMode.SemiAuto")
        else
            addUnique(tags, "FireMode.Manual")
        end

        local inferredMag = hasMag
            or hasTag(tags, "FireMode.Auto")
            or (hasTag(tags, "FireMode.SemiAuto") and not textMatchesAny(ctx, MANUAL_NEEDLES))
        if inferredMag then
            addUnique(tags, "Feed.DetachableMag")
        else
            addUnique(tags, "Feed.Internal")
        end
    end

    -- 2. Clothing Defense facets
    if cat == "Clothing" then
        local bite = tonumber(ctx and ctx.biteDefense) or 0
        local scratch = tonumber(ctx and ctx.scratchDefense) or 0
        local bullet = tonumber(ctx and ctx.bulletDefense) or 0
        local isFootwear = tostring(result.leaf or "") == "Footwear"
            or string.find(tostring(ctx and ctx.bodyLocationLower or ""), "shoes", 1, true) ~= nil
        if bullet >= 20 or (not isFootwear and bite >= 50 and scratch >= 65) or textMatchesAny(ctx, ARMOR_NEEDLES) then
            addUnique(tags, "Protection.Armored")
        elseif bite >= 10 or scratch >= 15 or (bite + scratch) >= 20 then
            addUnique(tags, "Protection.Light")
        end
    end

    -- 3. Safety Quarantine facets
    if cat ~= "Literature" and cat ~= "Food" then
        if textMatchesAny(ctx, EXPLOSIVE_NEEDLES)
            or matchesWordAny(ctx, WORD_EXPLOSIVE_NEEDLES)
            or TagEvidence.has(ctx, "explosive")
        then
            addUnique(tags, "Hazard.Explosive")
        end
    end

    local cond = tonumber(ctx and ctx.currentCondition)
    local hasCond = ctx and ctx.hasRuntimeCondition == true
    local idL = tostring(ctx and ctx.idLower or "")
    local isBroken = (hasCond and cond ~= nil and cond <= 0)
        or (string.sub(idL, 1, 6) == "broken")
        or textMatchesAny(ctx, BROKEN_NEEDLES)
        or (tostring(ctx and ctx.displayCategoryToken or "") == "broken")
    if isBroken then
        addUnique(tags, "Hazard.Broken")
    end

    result.tags = tags
    return result
end

return Filter
