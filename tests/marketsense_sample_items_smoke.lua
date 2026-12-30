local T = require "tests/support/test"
T.addPackagePaths()

_G.unpack = _G.unpack or table.unpack
_G.getModStorage = function()
    return {
        reader = function() return nil end,
        writer = function()
            return {
                write = function() end,
                close = function() end,
            }
        end,
    }
end

local api = assert(require "MarketSense/MS_PublicAPI")
local registry = assert(MarketSense.ItemsRegistry)

local categories = {
    "Food", "Beverage", "Liquid", "Medical", "Tool", "Weapon",
    "Clothing", "Container", "Electronics", "Literature", "Building",
    "Resource", "Misc",
}

local CRAFT_AXIS = { "Craft.Improvised", "Craft.Handcrafted", "Craft.Manufactured", "Craft.Forged", "Craft.Military" }
local TRADE_AXIS = { "Trade.Staple", "Trade.Specialty", "Trade.Luxury" }

local items = {}
for index = 1, 4412 do
    local prefixChar = string.char(65 + ((math.floor((index - 1) / 13) + index - 1) % 26))
    local fullType = string.format("%sMod.%sItem%04d", prefixChar, prefixChar, index)
    local cat = categories[((index - 1) % #categories) + 1]
    local sub = (cat == "Liquid" and "Fuel") or (cat == "Beverage" and "Water") or "General"
    local isModded = (index % 5 == 0)
    local rarityTag = (index % 25 == 0) and "Rarity.Rare"
        or ((index % 7 == 0) and "Rarity.Uncommon" or "Rarity.Common")
    local tierTag = "Tier." .. tostring(((index - 1) % 5) + 1)
    local craftTag = CRAFT_AXIS[((index - 1) % #CRAFT_AXIS) + 1]
    local tradeTag = (index % 97 == 0) and "Trade.Unsellable"
        or TRADE_AXIS[((index - 1) % #TRADE_AXIS) + 1]
    items[fullType] = {
        fullType = fullType,
        moduleName = prefixChar .. "Mod",
        typeName = string.format("%sItem%04d", prefixChar, index),
        sourceModId = isModded and "WorkshopMod" or "Vanilla",
        category = cat,
        subcategory = sub,
        primary = cat,
        price = 10 + (index % 200),
        stock = { min = 1, max = 5 + (index % 4) },
        tags = { cat, rarityTag, tierTag, craftTag, tradeTag },
        expandedTags = {
            cat, rarityTag, tierTag, craftTag, tradeTag,
            (index % 10 == 0) and "Theme.Winter" or "Theme.General",
        },
        policyBlocked = (index == 100),
        availability = {
            status = (index % 73 == 0) and "unobtainable" or "obtainable",
            obtainable = (index % 73 ~= 0),
        },
    }
end

MarketSense.Config.ItemRegistryRevision = 200
registry.state.loaded = true
registry.state.stale = false
registry.state.catalog = { items = items, total = 4412 }
registry.ensureLoaded = function() return registry.state.catalog end
registry.invalidateQuery()

-- 1. O(limit) probes without post-filters + A-Z reachability beyond alphabetical 32
local rows, err, meta = api.SampleItems({ category = "Food", seed = 42, limit = 16 })
T.equal(err, nil, "sample food no error")
T.equal(#rows, 16, "sample food exact limit")
T.equal(meta.probes, 16, "sample without post-filter is O(limit)")
local seen = {}
local letters = {}
for _, r in ipairs(rows) do
    T.equal(seen[r.fullType], nil, "sample has no duplicates")
    seen[r.fullType] = true
    T.equal(r.category, "Food", "sample respects category")
    T.truthy(r.price ~= nil and r.price > 0, "sample includes price")
    T.truthy(r.stock and r.stock.max > 0, "sample includes stock range")
    T.equal(r.tags, nil, "tags omitted by default")
    letters[string.sub(r.fullType, 1, 1)] = true
end
local distinctLetters = 0
for _ in pairs(letters) do distinctLetters = distinctLetters + 1 end
T.truthy(distinctLetters >= 8, "sample spans A-Z catalog (got " .. distinctLetters .. " letters)")

-- 2. Determinism
local rowsSame = api.SampleItems({ category = "Food", seed = 42, limit = 16 })
for i = 1, #rows do
    T.equal(rowsSame[i].fullType, rows[i].fullType, "same seed yields identical order")
end
local rowsDiff = api.SampleItems({ category = "Food", seed = 999, limit = 16 })
local anyDiff = false
for i = 1, #rows do
    if rowsDiff[i].fullType ~= rows[i].fullType then anyDiff = true break end
end
T.truthy(anyDiff, "different seed yields different sample")

-- 3. Subcategory composite key + bare subcategory with category
local fuelRows, fuelErr = api.SampleItems({ subcategory = "Liquid.Fuel", seed = 7, limit = 10 })
T.equal(fuelErr, nil, "subcategory sample no error")
T.truthy(#fuelRows == 10, "subcategory Liquid.Fuel sampled")
for _, r in ipairs(fuelRows) do
    T.equal(r.category, "Liquid", "fuel category")
    T.equal(r.subcategory, "Fuel", "fuel subcategory")
end

local waterRows = api.SampleItems({ category = "Beverage", subcategory = "Water", seed = 3, limit = 6 })
T.equal(#waterRows, 6, "bare subcategory resolved with category")
for _, r in ipairs(waterRows) do
    T.equal(r.category, "Beverage", "water category")
end

-- 4. Modded-only & vanilla-only & policyBlocked exclusion
local moddedRows = api.SampleItems({ moddedOnly = true, seed = 11, limit = 20 })
T.equal(#moddedRows, 20, "modded sample limit")
for _, r in ipairs(moddedRows) do
    T.equal(r.sourceModId, "WorkshopMod", "moddedOnly excludes vanilla")
    T.truthy(r.availability and r.availability.obtainable, "obtainableOnly default true")
end

local vanillaRows = api.SampleItems({ vanillaOnly = true, seed = 13, limit = 20 })
T.equal(#vanillaRows, 20, "vanilla sample limit")
for _, r in ipairs(vanillaRows) do
    T.equal(r.sourceModId, "Vanilla", "vanillaOnly excludes modded")
end

-- Ensure policyBlocked item 100 never appears
local blockedCheck = api.SampleItems({ seed = 1, limit = 256, obtainableOnly = false })
for _, r in ipairs(blockedCheck) do
    T.truthy(r.fullType ~= "VMod.VItem0100", "policyBlocked excluded from SampleItems")
end

-- 5. Tag + rarity + price bounds + includeTags
local rareWinter = api.SampleItems({
    tag = "Theme.Winter",
    rarity = "Rare",
    minPrice = 20,
    maxPrice = 150,
    includeTags = true,
    seed = 55,
    limit = 12,
})
T.truthy(#rareWinter > 0, "tag+rarity+price filter finds items")
for _, r in ipairs(rareWinter) do
    T.truthy(r.price >= 20 and r.price <= 150, "price bounds enforced")
    T.truthy(type(r.expandedTags) == "table", "includeTags returns expandedTags")
end

-- 5b. Orthogonal multi-value axis lists + minTier/maxTier + excludeTags
local lowTier = api.SampleItems({
    category = "Weapon",
    craft = { "Improvised", "Handcrafted", "Manufactured" },
    trade = { "Staple", "Specialty" },
    rarity = { "Common", "Uncommon" },
    maxTier = 2,
    excludeTags = { "Trade.Unsellable", "Hazard.Broken" },
    includeTags = true,
    seed = 77,
    limit = 16,
})
T.truthy(#lowTier > 0, "multi-axis maxTier=2 finds items")
local function hasTag(list, want)
    for i = 1, #(list or {}) do
        if list[i] == want then return true end
    end
    return false
end
for _, r in ipairs(lowTier) do
    T.truthy(hasTag(r.tags, "Tier.1") or hasTag(r.tags, "Tier.2"), "maxTier=2 enforces Tier 1..2")
    T.truthy(
        hasTag(r.tags, "Craft.Improvised")
            or hasTag(r.tags, "Craft.Handcrafted")
            or hasTag(r.tags, "Craft.Manufactured"),
        "craft array filter enforced"
    )
    T.truthy(hasTag(r.tags, "Trade.Staple") or hasTag(r.tags, "Trade.Specialty"), "trade array filter enforced")
    T.truthy(hasTag(r.tags, "Rarity.Common") or hasTag(r.tags, "Rarity.Uncommon"), "rarity array filter enforced")
    T.truthy(not hasTag(r.tags, "Trade.Unsellable"), "excludeTags enforced")
end

local highTier = api.SampleItems({
    minTier = 4,
    maxTier = 5,
    craft = { Military = true, Forged = true },
    excludeTags = { ["Trade.Unsellable"] = true },
    includeTags = true,
    seed = 88,
    limit = 12,
})
T.truthy(#highTier > 0, "set-based craft + minTier=4..5 finds items")
for _, r in ipairs(highTier) do
    T.truthy(hasTag(r.tags, "Tier.4") or hasTag(r.tags, "Tier.5"), "minTier=4 enforces Tier 4..5")
    T.truthy(hasTag(r.tags, "Craft.Military") or hasTag(r.tags, "Craft.Forged"), "craft set filter enforced")
    T.truthy(not hasTag(r.tags, "Trade.Unsellable"), "set-based excludeTags enforced")
end

-- 6. Revision invalidation & stale catalog guard
items["ZMod.ZZNewObtainable"] = {
    fullType = "ZMod.ZZNewObtainable",
    moduleName = "ZMod",
    typeName = "ZZNewObtainable",
    sourceModId = "NewMod",
    category = "Misc",
    subcategory = "Relic",
    primary = "Misc",
    price = 500,
    stock = { min = 1, max = 1 },
    tags = { "Misc", "Rarity.UltraRare" },
    expandedTags = { "Misc", "Rarity.UltraRare" },
    availability = { status = "obtainable", obtainable = true },
}
MarketSense.Config.ItemRegistryRevision = 201
local relicRows = api.SampleItems({ subcategory = "Misc.Relic", seed = 1, limit = 4 })
T.equal(#relicRows, 1, "revision bump indexes new subcategory")
T.equal(relicRows[1].fullType, "ZMod.ZZNewObtainable", "new item immediately reachable")

registry.state.stale = true
local staleRows, staleErr = api.SampleItems({ limit = 8 })
T.equal(#staleRows, 0, "stale catalog returns empty")
T.equal(staleErr, "catalog_not_ready", "stale catalog error")
registry.state.stale = false

T.finish("marketsense_sample_items_smoke")
