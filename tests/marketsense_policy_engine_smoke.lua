local T = require "tests/support/test"
T.addPackagePaths()

local serverRoot = T.modRoot .. "/common/media/lua/server/"
local clientRoot = T.modRoot .. "/common/media/lua/client/"
package.path = serverRoot .. "?.lua;" .. clientRoot .. "?.lua;" .. package.path

_G.unpack = _G.unpack or table.unpack
local mem = T.installMemoryStorage()

local StoreManager = require "PsychopatzCore/Storage/PsychopatzStoreManager"
local WorldAnchor = require "PsychopatzCore/Storage/PsychopatzWorldAnchor"
local Transport = require "PsychopatzCore/Runtime/PC_Transport"

-- Mount a synthetic world UUID for world-scoped PZS1 policy shard tests
local TEST_WORLD_UUID = WorldAnchor.generateUuid("ms_policy_test")
assert(StoreManager.mountWorld(TEST_WORLD_UUID))

local mockServer, mockClient = false, false
_G.isServer = function() return mockServer end
_G.isClient = function() return mockClient end
_G.isCoopHost = function() return false end
_G.getActivatedMods = function() return { "MarketSense", "PsychopatzCore" } end

local api = assert(require "MarketSense/MS_PublicAPI")
local PolicySchema = assert(require "MarketSense/Policy/MS_PolicySchema")
local PolicyStore = assert(require "MarketSense/Policy/MS_PolicyStore")
local PolicyEngine = assert(require "MarketSense/Policy/MS_PolicyEngine")
local PolicyServer = assert(require "MarketSense/MS_PolicyServer")
local PolicyClient = assert(require "MarketSense/MS_PolicyClient")
local Registry = assert(MarketSense.ItemsRegistry)

-- Seed a compact live catalog with Vanilla + Modded + Rare items
local function makeEntry(ft, cat, sub, modId, score, tags, smin, smax)
    local modName, typeName = string.match(ft, "^([^%.]+)%.(.+)$")
    return {
        fullType = ft,
        moduleName = modName,
        typeName = typeName,
        sourceModId = modId,
        sourceModName = modId,
        category = cat,
        subcategory = sub,
        primary = tags[1] or cat,
        tags = tags,
        expandedTags = tags,
        intrinsicScore = score,
        basePrice = score,
        rawScore = score,
        price = 10,
        baseStock = { min = smin or 2, max = smax or 10 },
        stock = { min = smin or 2, max = smax or 10 },
        availability = { status = "obtainable", obtainable = true },
    }
end

Registry.state.loaded = true
Registry.state.stale = false
Registry.state.catalog = {
    items = {
        ["Base.Apple"] = makeEntry("Base.Apple", "Food", "Perishable", "Vanilla", 12, { "Food", "FoodPerishable", "Rarity.Common" }, 2, 10),
        ["Base.TinnedBeans"] = makeEntry("Base.TinnedBeans", "Food", "NonPerishable", "Vanilla", 18, { "Food", "FoodNonPerishable", "Rarity.Common" }, 2, 10),
        ["Base.RareSword"] = makeEntry("Base.RareSword", "Weapon", "Melee", "Vanilla", 50, { "Weapon", "WeaponMelee", "Rarity.Rare" }, 1, 2),
        ["Brita.M4A1"] = makeEntry("Brita.M4A1", "Weapon", "Ranged", "Brita", 65, { "Weapon", "WeaponRanged", "Rarity.Rare" }, 1, 3),
    },
    total = 4,
}
MarketSense.Config.MasterList = Registry.state.catalog.items
MarketSense.Config.ItemRegistryRevision = 10

_G.SandboxVars = { MarketSense = { PriceVariationPercent = 0 } }
PolicyEngine.ResetPolicy()

local baseApple = api.GetPrice("Base.Apple")
local baseBeans = api.GetPrice("Base.TinnedBeans")
local baseSword = api.GetPrice("Base.RareSword")
local baseM4 = api.GetPrice("Brita.M4A1")
T.truthy(baseApple > 0 and baseBeans > 0 and baseSword > 0 and baseM4 > 0, "baseline prices ready")

-- 1. Layered policy: Base.Apple = $500 exact, Rarity.Rare = 200% + $40, Food.NonPerishable = 150%, Brita mod = 150% + stock 50%
local challenge = {
    meta = { name = "Harsh Apple Challenge", author = "Psychopatz", description = "Expensive apples and rare gear" },
    global = { globalPricePercent = 100, priceVariationPercent = 0 },
    subcategories = {
        ["Food.NonPerishable"] = { pricePercent = 150 },
    },
    tags = {
        ["Rarity.Rare"] = { pricePercent = 200, add = 40 },
    },
    mods = {
        ["Brita"] = { pricePercent = 150, stockPercent = 50 },
        ["UnloadedModXYZ"] = { pricePercent = 300 },
    },
    items = {
        ["Base.Apple"] = { price = 500, stockMin = 1, stockMax = 2, reason = "Luxury apple" },
        ["UnloadedModXYZ.GhostItem"] = { price = 999 },
    },
    rules = {
        blacklist = { "Base.TinnedBeans" },
        blacklistPatterns = { "[unclosed-bad-pattern" }, -- must be safely skipped!
        whitelist = {},
    },
}

-- Preview side-effect-free check BEFORE applying
local previewApple = api.PreviewPolicyForItem("Base.Apple", challenge)
T.equal(previewApple.price, 500, "PreviewPolicyForItem returns exact draft price $500")
T.equal(previewApple.stock.max, 2, "PreviewPolicyForItem reflects draft stock override")
T.equal(api.GetPrice("Base.Apple"), baseApple, "PreviewPolicyForItem does not mutate live price")

-- Apply policy live!
local okApply, applied, warnings = api.ApplyPolicy(challenge)
T.truthy(okApply, "ApplyPolicy succeeds")
T.truthy(#warnings == 1, "malformed blacklist pattern safely skipped with warning")
T.equal(api.GetPrice("Base.Apple"), 500, "Base.Apple overridden to exact $500")
local appleStock = api.GetStockRange("Base.Apple")
T.equal(appleStock.min, 1, "Base.Apple stockMin applied")
T.equal(appleStock.max, 2, "Base.Apple stockMax applied")
T.truthy(api.GetPrice("Base.RareSword") > baseSword * 1.8, "Rarity.Rare 200% + $40 increases RareSword price sharply")
T.truthy(api.GetPrice("Brita.M4A1") > baseM4 * 2.5, "Brita mod 150% stacks cleanly with Rarity.Rare")
T.equal(api.GetStockRange("Brita.M4A1").max, 2, "Brita stockPercent 50% scales 3 -> 2")

-- 2. Live mid-game blacklist & whitelist without rebuilding catalog!
local beansRow, beansErr = api.GetCatalogItem("Base.TinnedBeans")
T.equal(beansRow, nil, "blacklisted Base.TinnedBeans hidden from GetCatalogItem immediately")
T.equal(beansErr, "item_blacklisted", "returns item_blacklisted")
local foodRows = api.QueryItems({ category = "Food", limit = 16 })
T.equal(#foodRows, 1, "QueryItems excludes blacklisted Food item immediately")
T.equal(foodRows[1].fullType, "Base.Apple", "remaining Food item is Base.Apple")

-- Whitelist overrides blacklist live
applied.rules.whitelist = { "Base.TinnedBeans" }
api.ApplyPolicy(applied)
local restoredBeans = api.GetCatalogItem("Base.TinnedBeans")
T.truthy(restoredBeans ~= nil, "whitelisting Base.TinnedBeans restores it live without rebuild")
T.truthy(api.GetPrice("Base.TinnedBeans") > baseBeans, "Food.NonPerishable 150% applies to restored TinnedBeans")

-- Disable entire Brita mod live
applied.mods["Brita"].disabled = true
api.ApplyPolicy(applied)
local m4Row, m4Err = api.GetCatalogItem("Brita.M4A1")
T.equal(m4Row, nil, "disabling Brita mod hides Brita.M4A1 from market live")
T.equal(m4Err, "item_blacklisted", "disabled mod item reports item_blacklisted")

-- 3. Share code encode/decode + CRC32 tamper detection + dormant mod preservation
local code, codeErr = api.ExportPolicyShareCode(applied)
T.truthy(code ~= nil and string.sub(code, 1, 4) == "MS1:", "MS1 share code exported: " .. tostring(codeErr))
local decoded, decErr = api.ImportPolicyShareCode(code, false)
T.truthy(decoded ~= nil and decErr == nil, "MS1 share code decodes cleanly")
T.equal(decoded.items["Base.Apple"].price, 500, "share code preserves Base.Apple override")
T.equal(decoded.mods["UnloadedModXYZ"].pricePercent, 300, "share code preserves dormant unloaded mod rule")
T.equal(decoded.items["UnloadedModXYZ.GhostItem"].price, 999, "share code preserves dormant unloaded item rule")

local diffRows, diffCounts = PolicySchema.DiffSummary(decoded, Registry.state.catalog.items, { MarketSense = true, Brita = true })
T.truthy(#diffRows >= 6, "DiffSummary lists non-default rules")
T.equal(diffCounts.dormant, 2, "DiffSummary flags unloaded mod & item as dormant")

local tampered = string.gsub(code, "500", "501", 1)
local badDecoded, badErr = api.ImportPolicyShareCode(tampered, false)
T.equal(badDecoded, nil, "tampered share code rejected")
T.equal(badErr, "checksum_mismatch", "CRC32 detects tampered share code")

-- 4. Local Preset Library Save / List / Load / Delete
local okSave, slug = api.SavePreset("Harsh Apple Challenge", decoded)
T.truthy(okSave and slug == "harsh_apple_challenge", "preset saved to LocalStore")
local list = api.ListPresets()
T.equal(#list, 1, "ListPresets returns saved preset")
T.equal(list[1].name, "Harsh Apple Challenge", "preset name preserved")
local loadedPreset = assert(api.LoadPreset(slug))
T.equal(loadedPreset.items["Base.Apple"].price, 500, "LoadPreset round-trips policy")
T.truthy(api.DeletePreset(slug), "DeletePreset removes preset")
T.equal(#api.ListPresets(), 0, "preset deleted from index")

-- 5. Pre-game pending staging -> Server adoption into World PZS1 Shard
api.ResetPolicy()
T.equal(api.GetPrice("Base.Apple"), baseApple, "ResetPolicy restores exact baseline Base.Apple price")
PolicyStore.SavePending(decoded)
PolicyServer.ResetSession()
local okHydrate, hydrateReason = PolicyServer.HydrateWorldPolicy()
T.truthy(okHydrate and hydrateReason == "adopted_pending", "new world adopts pending_policy.json")
T.equal(api.GetPrice("Base.Apple"), 500, "adopted pending policy active immediately")
T.truthy(mem.files["worlds/" .. TEST_WORLD_UUID .. "/marketsense/policy.b.bin"] ~= nil,
    "world policy persisted as PZS1 v2 shard under worlds/<uuid>/marketsense/")
local pendingAfter = PolicyStore.LoadPending()
T.equal(pendingAfter, nil, "pending_policy.json cleared after adoption")

-- 6. Dedicated MP Admin vs Non-Admin Authorization
mockServer, mockClient = true, false
local sentToClient = {}
_G.sendServerCommand = function(player, mod, cmd, args)
    sentToClient[#sentToClient + 1] = { player = player, mod = mod, cmd = cmd, args = args }
end
local normalPlayer = { getAccessLevel = function() return "none" end, getUsername = function() return "Bob" end }
local adminPlayer = { getAccessLevel = function() return "admin" end, getUsername = function() return "Admin" end }

local okDeny, denyReason = PolicyServer.HandleApply(normalPlayer, { policy = { items = { ["Base.Apple"] = { price = 1 } } } })
T.falsy(okDeny, "non-admin player rejected in MP")
T.equal(denyReason, "admin_required", "reports admin_required")
T.equal(api.GetPrice("Base.Apple"), 500, "rejected MP edit did not alter price")

local okAdmin = PolicyServer.HandleApply(adminPlayer, { policy = { items = { ["Base.Apple"] = { price = 777 } } } })
T.truthy(okAdmin, "admin player allowed to apply policy mid-game in MP")
T.equal(api.GetPrice("Base.Apple"), 777, "admin policy applied live to server catalog")

-- Verify remote client receiving PolicySync updates its local catalog immediately
mockServer, mockClient = false, true
api.ResetPolicy()
T.equal(api.GetPrice("Base.Apple"), baseApple, "client starts at baseline before sync")
PolicyClient.HandleSync({
    policy = { items = { ["Base.Apple"] = { price = 777 } } },
    revision = 99,
    fingerprint = "sync777",
})
T.equal(api.GetPrice("Base.Apple"), 777, "client applies PolicySync live")

T.finish("marketsense_policy_engine_smoke")
