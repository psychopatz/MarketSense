-- MS_filter_Craft.lua
-- Axis 1 (5 mutually exclusive tags): Provenance / Construction.
-- Craft.Improvised | Craft.Handcrafted | Craft.Forged | Craft.Manufactured | Craft.Military
-- Purely structural: Build 42 ScriptItem tags, weapon categories, loot exclusivity,
-- craft-recipe provenance, and armor/firearm mechanics. Zero hardcoded item IDs.

require "MarketSense/MS_Core"
require "MarketSense/MS_TagEvidence"
require "MarketSense/MS_ModHints"
require "MarketSense/MS_ItemAvailability"

MarketSense = MarketSense or {}
MarketSense.Filters = MarketSense.Filters or {}
MarketSense.Filters.Craft = MarketSense.Filters.Craft or {}

local Filter = MarketSense.Filters.Craft
local Core = MarketSense.Core
local TagEvidence = MarketSense.TagEvidence
local Availability = MarketSense.ItemAvailability

local IMPROVISED_NEEDLES = {
    "improvised", "makeshift", "crafted", "crude", "sharpened",
    "stoneblade", "stoneaxe", "stonehammer", "stoneknife", "stonemace", "stonespear",
    "_stone", "flint", "boneclub", "boneknife", "bonespear", "bonehook", "_bone",
    "scrapweapon", "scrapblade", "scrapclub", "scrapmace", "scrapspear", "spikedclub",
    "nailed", "plank_nail", "bat_nail", "spear_", "branch", "twigs", "rags", "rippedsheet",
    "zipgun", "pipeshotgun", "pipebomb", "molotov", "aerosolbomb", "flamebomb",
    "smokebomb", "firehardened", "whittled", "tied", "knapped",
}

local FORGED_NEEDLES = {
    "forged", "handforged", "smithed", "blacksmith", "anvil", "castiron",
    "wroughtiron", "machined", "welded", "tempered", "swordblade", "katana_forged",
    "metalhead", "ironingot", "steelingot", "smelted", "crucible",
    "chainmail", "cuirass_metal", "cuirass_coatofplates", "codpiece_metal",
    "gorget_metal", "thighmetal", "thigh_articmetal", "greave_", "vambrace_fullmetal",
}

local HANDCRAFTED_NEEDLES = {
    "handcrafted", "handmade", "handsewn", "knitted", "crocheted", "woven",
    "carved", "woodcarved", "pottery", "claypot", "claybowl", "claymug", "clayjar",
    "claybrick", "tanned", "leathercraft", "tailored", "quilted", "jarred",
    "pickled", "cured", "dried", "smoked", "fermented", "homebrew", "whittling",
    "carpentry", "masonry", "sewn", "patched", "braided",
}

local MILITARY_NEEDLES = {
    "military", "tactical", "army", "swat", "specops", "assault", "combatboot",
    "combathelmet", "kevlar", "ballistic", "bulletproof", "riot", "flak",
    "m16", "m14", "humvee", "alice", "molle", "ghillie", "nvg",
    "nightvision", "c4", "frag", "grenade", "landmine", "claymore", "flashbang",
    "armory", "munitions", "holosight", "acog", "reddot", "suppressor", "silencer",
    "camo", "desertcamo", "greencamo", "urbancamo", "woodland",
}

local MILITARY_LOOT_ROOMS = {
    armystorage = true,
    armyhangar = true,
    armybase = true,
    armysurplus = true,
    policestorage = true,
    policelockers = true,
    gunstore = true,
    gunstorecounter = true,
    gunstoredisplaycase = true,
    pawnshopguns = true,
    security = true,
    military = true,
}

local function hasCraftTag(tags)
    for i = 1, #(tags or {}) do
        if string.sub(tostring(tags[i]), 1, 6) == "Craft." then
            return tostring(tags[i])
        end
    end
    return nil
end

local function hasWeaponCategory(ctx, target)
    local lowerTarget = string.lower(target)
    for _, cat in ipairs(ctx and ctx.weaponCategories or {}) do
        local norm = string.lower(tostring(cat or ""))
        norm = string.gsub(norm, "^.*[%.:]", "")
        if norm == lowerTarget then return true end
    end
    return false
end

local function textMatchesAny(ctx, needles)
    if not ctx then return false end
    local idL = tostring(ctx.idLower or "")
    local nameL = tostring(ctx.displayNameLower or "")
    local catL = tostring(ctx.displayCategoryLower or "")
    for i = 1, #needles do
        local n = needles[i]
        if string.find(idL, n, 1, true)
            or string.find(nameL, n, 1, true)
            or string.find(catL, n, 1, true)
        then
            return true
        end
    end
    return false
end

local function hasMilitaryLootExclusivity(ctx)
    if not Availability or type(Availability.state) ~= "table" or Availability.state.built ~= true then
        return false
    end
    local avail = Availability.get(ctx and ctx.fullType)
    if type(avail) ~= "table" or type(avail.references) ~= "table" then
        return false
    end
    local total = 0
    local mil = 0
    for i = 1, #avail.references do
        local ref = string.lower(tostring(avail.references[i] or ""))
        if ref ~= "" then
            total = total + 1
            for room in pairs(MILITARY_LOOT_ROOMS) do
                if string.find(ref, room, 1, true) then
                    mil = mil + 1
                    break
                end
            end
        end
    end
    return total > 0 and (mil / total) >= 0.65
end

local function hasTag(tags, target)
    for i = 1, #(tags or {}) do
        if tags[i] == target then return true end
    end
    return false
end

local function resolveCraft(ctx, result)
    local tags = result.tags or {}
    local cat = tostring(result.category or "Misc")
    local dcToken = tostring(ctx and ctx.displayCategoryToken or "")
    local we = result.details and result.details.weaponEvidence or nil
    local marketRole = we and we.marketRole or nil

    -- 1. Military / tactical / ballistic armor / select-fire platforms
    local idLower = tostring(ctx and ctx.idLower or "")
    local bulletDef = tonumber(ctx and ctx.bulletDefense) or 0
    local isMedievalPlate = (cat == "Clothing") and textMatchesAny(ctx, FORGED_NEEDLES)
    local isCivilianHunting = (cat == "Clothing")
        and string.find(idLower, "hunting", 1, true) ~= nil
        and bulletDef < 25
    local isMilitaryArmor = (cat == "Clothing" and bulletDef >= 25 and not isMedievalPlate)
    local isAutoFirearm = hasTag(tags, "FireMode.Auto")
    local isMilitaryCombat = (not isMedievalPlate and not isCivilianHunting)
        and (cat == "Weapon" or cat == "Clothing" or cat == "Container" or cat == "Electronics")
        and (textMatchesAny(ctx, MILITARY_NEEDLES) or hasMilitaryLootExclusivity(ctx))
    if isAutoFirearm or isMilitaryArmor or isMilitaryCombat then
        return "Craft.Military", "military_evidence"
    end

    -- 2. Improvised / makeshift / primitive / salvage craft
    local isStoneToolOrWeapon = (cat == "Tool" or cat == "Weapon")
        and string.sub(idLower, 1, 5) == "stone"
        and string.find(idLower, "whetstone", 1, true) == nil
        and string.find(idLower, "sharpening", 1, true) == nil
        and string.find(idLower, "grinding", 1, true) == nil
    local isImprovisedWeapon = hasWeaponCategory(ctx, "Improvised")
        or dcToken == "weaponcrafted"
        or dcToken == "weaponimprovised"
        or marketRole == "improvised"
        or marketRole == "crafted"
        or TagEvidence.has(ctx, "improvised")
    local isCraftOnly = (ctx and ctx.isCraftRecipeProduct == true)
        and (ctx and ctx.canSpawnAsLoot ~= true)
    if isStoneToolOrWeapon then
        return "Craft.Improvised", "stone_tool_evidence"
    end
    if isImprovisedWeapon or textMatchesAny(ctx, IMPROVISED_NEEDLES) then
        if not textMatchesAny(ctx, FORGED_NEEDLES) then
            return "Craft.Improvised", "improvised_evidence"
        end
    end

    -- 3. Forged / smithed / machined metalcraft (never on Food dishes)
    local isDecorPlant = (cat == "Building" or cat == "Misc")
        and (string.find(idLower, "plant", 1, true) ~= nil or string.find(idLower, "flower", 1, true) ~= nil)
    if cat ~= "Food" and not isDecorPlant and (
        textMatchesAny(ctx, FORGED_NEEDLES)
        or TagEvidence.has(ctx, "forged")
        or TagEvidence.has(ctx, "blacksmith")
        or (TagEvidence.has(ctx, "metalworking") and isCraftOnly)
    ) then
        return "Craft.Forged", "forged_evidence"
    end

    -- 4. Handcrafted (carpentry, tailoring, pottery, preserving, leatherwork)
    if textMatchesAny(ctx, HANDCRAFTED_NEEDLES)
        or TagEvidence.has(ctx, "handcrafted")
        or (isCraftOnly and (cat == "Clothing" or cat == "Building" or cat == "Container" or cat == "Food" or cat == "Weapon"))
    then
        return "Craft.Handcrafted", "handcrafted_evidence"
    end

    -- 5. Optional modder hint fallback before commercial baseline
    local hints = MarketSense.GetModHints and MarketSense.GetModHints(ctx and ctx.sourceModId) or nil
    if type(hints) == "table" and type(hints.defaultCraft) == "string" and hints.defaultCraft ~= "" then
        local c = hints.defaultCraft
        if string.sub(c, 1, 6) ~= "Craft." then c = "Craft." .. c end
        return c, "mod_hint"
    end

    return "Craft.Manufactured", "commercial_baseline"
end

function Filter.apply(ctx, result)
    result = result or {}
    local tags = result.tags or {}
    local existing = hasCraftTag(tags)
    if existing then
        result.craft = string.sub(existing, 7)
        result.tags = tags
        return result
    end

    local craftTag, source = resolveCraft(ctx, result)
    tags[#tags + 1] = craftTag
    result.craft = string.sub(craftTag, 7)
    result.details = result.details or {}
    result.details.craftEvidence = {
        tag = craftTag,
        source = source,
    }
    result.tags = tags
    return result
end

return Filter
