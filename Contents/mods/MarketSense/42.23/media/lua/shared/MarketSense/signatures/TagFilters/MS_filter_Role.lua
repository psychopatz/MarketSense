-- MS_filter_Role.lua
-- Axis 5 (8 multi-label tags): Cross-Category Utility.
-- Role.WeaponCapable | Role.ToolCapable | Role.CookingVessel | Role.WaterCarrier |
-- Role.LightSource | Role.RepairMaterial | Role.Salvageable | Role.Storage

require "MarketSense/MS_TagEvidence"

MarketSense = MarketSense or {}
MarketSense.Filters = MarketSense.Filters or {}
MarketSense.Filters.Role = MarketSense.Filters.Role or {}

local Filter = MarketSense.Filters.Role
local TagEvidence = MarketSense.TagEvidence

local TOOL_SCRIPT_TAGS = {
    "hammer", "saw", "screwdriver", "wrench", "pipewrench", "lugwrench",
    "crowbar", "canopener", "scissors", "sewingneedle", "needle", "weldingmask",
    "blowtorch", "digplow", "cutplant", "sharpknife", "dullknife", "boltcutters",
    "sledgehammer", "fishingrod", "lighter", "matches", "bottleopener", "corkscrew",
    "pliers", "tongs", "chisel", "file", "handdrill", "drill", "jack", "tirepump",
}

local COOKING_VESSEL_NEEDLES = {
    "cookingpot", "saucepan", "fryingpan", "roastingpan", "bakingpan",
    "kettle", "skillet", "griddle", "teapot", "muffin", "cakepan", "dutchoven",
    "wok", "cauldron",
}

local LIGHT_NEEDLES = {
    "flashlight", "torch", "lantern", "candle", "headlamp", "lamp", "flare",
    "glowstick", "lighter", "matches",
}

local REPAIR_NEEDLES = {
    "woodglue", "glue", "epoxy", "ducttape", "scotchtape", "fiberglasstape",
    "adhesivetape", "maskingtape", "electricaltape", "solder",
    "weldingrod", "thread", "twine", "denimstrips", "leatherstrips", "patch",
    "whetstone", "sharpening", "guncleaning", "nails", "screws", "bolts",
    "tirepatch", "sealant", "caulk", "putty", "brazing", "rivet",
}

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

local function hasAnyScriptTag(ctx, list)
    for i = 1, #list do
        if TagEvidence.has(ctx, list[i]) then return true end
    end
    return false
end

function Filter.apply(ctx, result)
    result = result or {}
    local tags = result.tags or {}
    local cat = tostring(result.category or "Misc")
    local prim = tostring(result.primary or "")
    local we = result.details and result.details.weaponEvidence or nil

    -- 1. Role.WeaponCapable
    local isAmmoOrPart = string.find(prim, "Ammo", 1, true) ~= nil or prim == "WeaponPart"
    if not isAmmoOrPart and (
        (cat == "Weapon")
        or (we ~= nil and we.mechanicalClass ~= "WeaponPart")
        or ((tonumber(ctx and ctx.maxDamage) or 0) > 0)
    ) then
        addUnique(tags, "Role.WeaponCapable")
    end

    -- 2. Role.ToolCapable
    if cat == "Tool" or hasAnyScriptTag(ctx, TOOL_SCRIPT_TAGS) then
        addUnique(tags, "Role.ToolCapable")
    end

    -- 3. Role.CookingVessel
    if (cat == "Container" or cat == "Tool" or cat == "Misc")
        and (textMatchesAny(ctx, COOKING_VESSEL_NEEDLES)
            or (ctx and ctx.isCookable == true and (ctx.canStoreWater == true or (tonumber(ctx.fluidCapacity) or 0) > 0)))
    then
        addUnique(tags, "Role.CookingVessel")
    end

    -- 4. Role.WaterCarrier
    if ctx and (ctx.canStoreWater == true or (tonumber(ctx.fluidCapacity) or 0) > 0) then
        addUnique(tags, "Role.WaterCarrier")
    end

    -- 5. Role.LightSource
    if (ctx and (
            ctx.lightCanEmit == true
            or (tonumber(ctx.lightStrength) or 0) > 0
            or (tonumber(ctx.lightDistance) or 0) > 0
        ))
        or ((cat == "Electronics" or cat == "Tool" or cat == "Building") and textMatchesAny(ctx, LIGHT_NEEDLES))
    then
        addUnique(tags, "Role.LightSource")
    end

    -- 6. Role.RepairMaterial
    if (cat == "Resource" or cat == "Tool" or cat == "Misc")
        and textMatchesAny(ctx, REPAIR_NEEDLES)
    then
        addUnique(tags, "Role.RepairMaterial")
    end

    -- 7. Role.Salvageable
    if cat == "Electronics"
        or (cat == "Clothing" and not hasTag(tags, "Trade.Unsellable"))
        or (cat == "Resource" and string.find(prim, "Metal", 1, true) ~= nil)
        or TagEvidence.has(ctx, "scrap")
    then
        addUnique(tags, "Role.Salvageable")
    end

    -- 8. Role.Storage
    if cat == "Container" or ((tonumber(ctx and ctx.capacity) or 0) > 0) then
        addUnique(tags, "Role.Storage")
    end

    result.tags = tags
    return result
end

return Filter
