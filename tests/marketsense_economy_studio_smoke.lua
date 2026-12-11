local T = require "tests/support/test"
T.addPackagePaths()

local serverRoot = T.modRoot .. "/common/media/lua/server/"
local clientRoot = T.modRoot .. "/common/media/lua/client/"
package.path = serverRoot .. "?.lua;" .. clientRoot .. "?.lua;" .. package.path

_G.unpack = _G.unpack or table.unpack
local mem = T.installMemoryStorage()

local StoreManager = require "PsychopatzCore/Storage/PsychopatzStoreManager"
local WorldAnchor = require "PsychopatzCore/Storage/PsychopatzWorldAnchor"
local TEST_WORLD_UUID = WorldAnchor.generateUuid("ms_studio_test")
assert(StoreManager.mountWorld(TEST_WORLD_UUID))

local mockServer, mockClient = false, false
_G.isServer = function() return mockServer end
_G.isClient = function() return mockClient end
_G.isCoopHost = function() return false end
_G.getActivatedMods = function() return { "MarketSense", "PsychopatzCore", "Brita" } end

local clipboardBuffer = ""
_G.Clipboard = {
    setClipboard = function(val) clipboardBuffer = tostring(val or "") end,
    getClipboard = function() return clipboardBuffer end,
}

-- Lightweight ISButton / ISLabel / Sandbox screen boundary fakes for MS_SandboxStudioMount
local function makeWidget(kind, x, y, w, h, title, target, onclick)
    return {
        Type = kind,
        x = x, y = y, width = w, height = h,
        title = title, target = target, onclick = onclick,
        children = {},
        initialise = function() end,
        instantiate = function() end,
        enableAcceptColor = function(self) self.accepted = true end,
        setName = function(self, name) self.title = name end,
        addChild = function(self, child) self.children[#self.children + 1] = child end,
        getWidth = function(self) return self.width end,
        getHeight = function(self) return self.height end,
        getScrollHeight = function(self) return self.scrollHeight or self.height end,
        setScrollHeight = function(self, v) self.scrollHeight = v end,
    }
end
_G.ISButton = {
    new = function(_, x, y, w, h, title, target, onclick)
        return makeWidget("ISButton", x, y, w, h, title, target, onclick)
    end,
}
_G.ISLabel = {
    new = function(_, x, y, h, title)
        return makeWidget("ISLabel", x, y, 200, h, title)
    end,
}
_G.UIFont = { Small = "Small", Medium = "Medium", Large = "Large" }

local function makeSandboxScreen()
    return {
        createPanel = function(_, pageOrCat, maybePage)
            local page = type(maybePage) == "table" and maybePage or pageOrCat
            local panel = makeWidget("Panel", 0, 0, 680, 320)
            panel.controls = {}
            for _, s in ipairs(page and page.settings or {}) do
                panel.controls[s.name] = {}
            end
            return panel
        end,
    }
end
_G.SandboxOptionsScreen = makeSandboxScreen()
_G.ServerSettingsScreen = makeSandboxScreen()
_G.ISServerSandboxOptionsUI = makeSandboxScreen()

local api = assert(require "MarketSense/MS_PublicAPI")
local PolicyServer = assert(require "MarketSense/MS_PolicyServer")
local PolicyClient = assert(require "MarketSense/MS_PolicyClient")
local StudioModel = assert(require "MarketSense/EconomyStudio/MS_EconomyStudio_Model")
local StudioMount = assert(require "MarketSense/MS_SandboxStudioMount")
local Registry = assert(MarketSense.ItemsRegistry)

local function makeEntry(ft, cat, sub, modId, score, tags, smin, smax)
    local modName, typeName = string.match(ft, "^([^%.]+)%.(.+)$")
    return {
        fullType = ft, moduleName = modName, typeName = typeName,
        sourceModId = modId, sourceModName = modId,
        category = cat, subcategory = sub, primary = tags[1] or cat,
        tags = tags, expandedTags = tags,
        intrinsicScore = score, basePrice = score, rawScore = score, price = 25,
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
        ["Base.RareSword"] = makeEntry("Base.RareSword", "Weapon", "Melee", "Vanilla", 50, { "Weapon", "WeaponMelee", "Rarity.Rare" }, 1, 2),
        ["Brita.M4A1"] = makeEntry("Brita.M4A1", "Weapon", "Ranged", "Brita", 65, { "Weapon", "WeaponRanged", "Rarity.Rare" }, 1, 3),
    },
    total = 3,
}
MarketSense.Config.MasterList = Registry.state.catalog.items
_G.SandboxVars = { MarketSense = { PriceVariationPercent = 0 } }
api.ResetPolicy()

-- 1. StudioModel dynamic discovery, cascading preset sliders & live draft preview
local model = StudioModel.New({ mode = "live" })
T.truthy(model.canEdit, "SP player can edit in live mode")
T.falsy(model:isDirty(), "fresh model starts clean")

-- Selecting Abundant preset cascades all 5 global slider values immediately!
model:applyPreset(2)
T.equal(model:getEffectiveGlobal("economyPreset"), 2, "Abundant preset selected")
T.equal(model:getEffectiveGlobal("globalPricePercent"), 65, "Abundant cascades Global Price -> 65%")
T.equal(model:getEffectiveGlobal("globalStockPercent"), 140, "Abundant cascades Global Stock -> 140%")
T.equal(model:getEffectiveGlobal("rareItemPremiumPercent"), 75, "Abundant cascades Rare Premium -> 75%")
T.equal(model:getEffectiveGlobal("usedConditionImpactPercent"), 80, "Abundant cascades Wear Impact -> 80%")

-- Human-readable Active Changes diff (never raw '2' or raw 'economyPreset')
local presetDiffRows = model:getDiffSummary()
local foundPresetRow = nil
for _, r in ipairs(presetDiffRows) do
    if r.key == "economyPreset" then foundPresetRow = r end
end
T.truthy(foundPresetRow ~= nil, "preset change appears in Active Changes")
T.equal(foundPresetRow.displayTitle, "Economy Preset", "Active Changes uses human-friendly title")
T.contains(foundPresetRow.summary, "Abundant", "Active Changes explains preset name & effects")

-- Dragging one slider away from Abundant automatically switches Economy Preset to Custom (4)
model:setGlobal("globalPricePercent", 115)
T.equal(model:getEffectiveGlobal("economyPreset"), 4, "diverging slider auto-switches preset to Custom (4)")
T.equal(model:getEffectiveGlobal("globalStockPercent"), 140, "other sliders retain their visible values")

-- Reset back to Standard before custom item/tag/mod checks
model:resetDraft()

local catNodes = model:getCategoryNodes()
T.truthy(#catNodes >= 13, "category tree includes all 13 root categories + discovered subcategories")

local rqRows = model:getTagAndModEntries("rarity_quality", "rare")
T.truthy(#rqRows >= 1, "Rarity & Quality filter discovers Rarity.Rare")
local modRows = model:getTagAndModEntries("mods", "brita")
T.truthy(#modRows >= 1 and modRows[1].key == "Brita", "Mods filter discovers loaded Brita mod")

-- Edit Base.Apple, Rarity.Rare, Brita mod, and blacklist pattern
model:setMeta("Streamer Harsh Economy", "Expensive apples and rare loot", "Psychopatz")
model:setItemRule("Base.Apple", { price = 600, stockMin = 1, stockMax = 1 })
model:setTagRule("Rarity.Rare", { pricePercent = 250 })
model:setModRule("Brita", { pricePercent = 150, stockPercent = 50 })
T.truthy(model:addPattern("blacklist", "^Base%.Debug"), "valid Lua pattern admitted")
local okBadPat = model:addPattern("blacklist", "[unclosed")
T.falsy(okBadPat, "malformed Lua pattern rejected before draft mutation")
T.truthy(model:isDirty(), "edits mark draft dirty")

local applePrev = model:previewItem("Base.Apple")
T.equal(applePrev.previewPrice, 600, "live preview computes $600 for Base.Apple without mutating world")
T.truthy(api.GetPrice("Base.Apple") ~= 600, "live world price unchanged before Apply")

-- 2. Clipboard share code round-trip
local okCopy, shareCode = model:copyShareCodeToClipboard()
T.truthy(okCopy and string.sub(shareCode, 1, 4) == "MS1:", "MS1 share code copied to Clipboard")

local model2 = StudioModel.New({ mode = "live" })
local okPaste = model2:pasteShareCodeFromClipboard()
T.truthy(okPaste, "MS1 share code pasted and decoded from Clipboard")
T.equal(model2:getDraft().items["Base.Apple"].price, 600, "pasted draft preserves Base.Apple=$600")
T.equal(model2:getDraft().tags["Rarity.Rare"].pricePercent, 250, "pasted draft preserves Rarity.Rare=250%")

-- 3. Diff summary & per-rule revert
local diffRows, diffCounts = model2:getDiffSummary()
T.truthy(#diffRows >= 4, "DiffSummary exposes all active custom rules")
T.equal(diffCounts.items, 1, "DiffSummary counts 1 item override")
model2:revertDiffRow({ section = "items", key = "Base.Apple" })
T.equal(model2:getDraft().items["Base.Apple"], nil, "revertDiffRow removes individual item override")

-- 4. Apply live in SP
local okApply = model:applyDraft()
T.truthy(okApply, "SP applyDraft submits through PolicyClient -> PolicyServer loopback")
T.falsy(model:isDirty(), "model clears dirty flag after Apply")
T.equal(api.GetPrice("Base.Apple"), 600, "live world Base.Apple is now $600")

-- 5. Read-only MP client enforcement
mockServer, mockClient = false, true
_G.getPlayer = function()
    return { getAccessLevel = function() return "none" end }
end
local roModel = StudioModel.New({ mode = "live" })
T.falsy(roModel.canEdit, "regular MP client opens Studio in read-only mode")
local okEdit, editErr = roModel:setItemRule("Base.Apple", { price = 1 })
T.falsy(okEdit and editErr == nil, "read-only model rejects mutations")
T.equal(editErr, "read_only", "read-only rejection returns read_only")
mockServer, mockClient = false, false

-- 6. Pre-game staging mode
local preModel = StudioModel.New({ mode = "pregame" })
T.truthy(preModel.canEdit, "pre-game Studio is always editable")
preModel:setItemRule("Base.Apple", { price = 888 })
T.truthy(preModel:applyDraft(), "pre-game applyDraft stages pending_policy.json")
T.truthy(mem.files["local/marketsense/pending_policy.json"] ~= nil, "pending_policy.json written via Core LocalStore")

-- 7. Sandbox tab button injection across SandboxOptionsScreen, ServerSettingsScreen, and ISServerSandboxOptionsUI
local msPage = { settings = { { name = "MarketSense.EconomyPreset" }, { name = "MarketSense.GlobalPricePercent" } } }
local otherPage = { settings = { { name = "Zombies" } } }

local spPanel = SandboxOptionsScreen:createPanel(msPage)
T.truthy(spPanel._msEconomyStudioButton ~= nil, "button mounted inside MarketSense tab on SandboxOptionsScreen")
T.truthy(spPanel._msEconomyStudioButton.accepted == true, "button uses accept styling")
T.truthy(spPanel._msEconomyStudioStatusLabel ~= nil, "active policy summary label mounted below button")
local childCountBefore = #spPanel.children
T.falsy(StudioMount.AttachToPanel(spPanel, msPage, "pregame"), "duplicate AttachToPanel is blocked")
T.equal(#spPanel.children, childCountBefore, "no duplicate buttons added")

local unrelatedPanel = SandboxOptionsScreen:createPanel(otherPage)
T.equal(unrelatedPanel._msEconomyStudioButton, nil, "unrelated sandbox tab is untouched")

local srvPanel = ServerSettingsScreen:createPanel("Sandbox", msPage)
T.truthy(srvPanel._msEconomyStudioButton ~= nil, "button mounted inside MarketSense tab on ServerSettingsScreen")

local adminPanel = ISServerSandboxOptionsUI:createPanel(msPage)
T.truthy(adminPanel._msEconomyStudioButton ~= nil, "button mounted inside MarketSense tab on ISServerSandboxOptionsUI")

T.finish("marketsense_economy_studio_smoke")
