-- Single authoritative MarketSense Economy Policy compiler & runtime applier.
-- Layers: Built-in Defaults -> Sandbox Options -> Active MarketSense.Policy
-- Compiles once into O(1) lookup tables so GetPrice stays ~0.001 ms/call and
-- mid-game whitelist/blacklist/override changes apply live without a 4k re-scan.

local Schema = require "MarketSense/Policy/MS_PolicySchema"

MarketSense = MarketSense or {}
MarketSense.PolicyEngine = MarketSense.PolicyEngine or {}

local Engine = MarketSense.PolicyEngine

Engine._activePolicy = Engine._activePolicy or Schema.NewEmpty()
Engine._compiled = Engine._compiled or nil
Engine._policyRevision = tonumber(Engine._policyRevision) or 0
Engine._fingerprint = Engine._fingerprint or Schema.Fingerprint(Engine._activePolicy)

local function toModifierOverlay(rawMap, allowDisabled)
    local out = {}
    for key, rule in pairs(rawMap or {}) do
        if type(rule) == "table" then
            local mult = rule.pricePercent ~= nil and (tonumber(rule.pricePercent) / 100.0) or nil
            local stockMult = rule.stockPercent ~= nil and (tonumber(rule.stockPercent) / 100.0) or nil
            out[key] = {
                add = tonumber(rule.add),
                mult = mult,
                minPrice = tonumber(rule.minPrice),
                stockMult = stockMult,
                disabled = allowDisabled and rule.disabled == true or nil,
                reason = rule.reason,
            }
        end
    end
    return out
end

local function toItemOverlay(rawItems)
    local out = {}
    for fullType, rule in pairs(rawItems or {}) do
        if type(rule) == "table" then
            local stock = nil
            if rule.stockMin ~= nil or rule.stockMax ~= nil then
                stock = {
                    min = rule.stockMin,
                    max = rule.stockMax,
                }
            end
            out[fullType] = {
                price = tonumber(rule.price),
                add = tonumber(rule.add),
                mult = tonumber(rule.mult),
                minPrice = tonumber(rule.minPrice),
                stock = stock,
                addTags = rule.addTags,
                removeTags = rule.removeTags,
                reason = rule.reason,
            }
        end
    end
    return out
end

function Engine.Compile(policy)
    local clean = Schema.Sanitize(policy)
    local categories = toModifierOverlay(clean.categories, false)
    local subcategories = toModifierOverlay(clean.subcategories, false)
    local tags = toModifierOverlay(clean.tags, false)
    local mods = toModifierOverlay(clean.mods, true)
    local items = toItemOverlay(clean.items)

    local disabledMods = {}
    for modKey, rule in pairs(mods) do
        if rule.disabled == true then
            disabledMods[modKey] = true
        end
    end

    local blacklistSet, whitelistSet = {}, {}
    local r = clean.rules or {}
    for i = 1, #(r.blacklist or {}) do blacklistSet[r.blacklist[i]] = true end
    for i = 1, #(r.whitelist or {}) do whitelistSet[r.whitelist[i]] = true end

    return {
        policy = clean,
        global = clean.global or {},
        categories = categories,
        subcategories = subcategories,
        tags = tags,
        mods = mods,
        disabledMods = disabledMods,
        items = items,
        rules = {
            blacklistSet = blacklistSet,
            whitelistSet = whitelistSet,
            blacklistPatterns = r.blacklistPatterns or {},
            whitelistPatterns = r.whitelistPatterns or {},
        },
        fingerprint = Schema.Fingerprint(clean),
    }
end

function Engine.GetActivePolicy()
    return Schema.Clone(Engine._activePolicy)
end

function Engine.GetCompiled()
    if not Engine._compiled then
        Engine._compiled = Engine.Compile(Engine._activePolicy)
    end
    return Engine._compiled
end

function Engine.GetRevision()
    return Engine._policyRevision
end

function Engine.GetFingerprint()
    return Engine._fingerprint
end

local function overlayGlobalOntoConfig(compiled)
    local cfg = MarketSense and MarketSense.ItemRuntimeConfig
    if type(cfg) ~= "table" then return end
    local g = compiled.global or {}

    local presetId = g.economyPreset or cfg.pricing.economyPreset or 1
    local preset = Schema.GetPresetProfile(presetId)
    cfg.pricing.economyPreset = presetId

    -- WYSIWYG preset values: when a preset (Standard/Abundant/Harsh) is active,
    -- its explicit percentages become the baseline; explicit slider values override
    -- directly without double-multiplying.
    local usePresetDefaults = (g.economyPreset ~= nil)
    local gp = g.globalPricePercent
        or (usePresetDefaults and preset.globalPricePercent)
        or cfg.pricing.globalPricePercent
        or preset.globalPricePercent
    cfg.pricing.globalPricePercent = gp
    cfg.pricing.baseMultiplier = gp / 100.0

    local gs = g.globalStockPercent
        or (usePresetDefaults and preset.globalStockPercent)
        or cfg.stock.globalStockPercent
        or preset.globalStockPercent
    cfg.stock.globalStockPercent = gs
    cfg.stock.globalMultiplier = gs / 100.0

    local rp = g.rareItemPremiumPercent
        or (usePresetDefaults and preset.rareItemPremiumPercent)
        or cfg.pricing.rareItemPremiumPercent
        or preset.rareItemPremiumPercent
    cfg.pricing.rareItemPremiumPercent = rp
    cfg.pricing.rarePremiumMultiplier = rp / 100.0

    local cp = g.usedConditionImpactPercent
        or (usePresetDefaults and preset.usedConditionImpactPercent)
        or cfg.pricing.usedConditionImpactPercent
        or preset.usedConditionImpactPercent
    cfg.pricing.usedConditionImpactPercent = cp
    cfg.pricing.conditionImpactMultiplier = cp / 100.0

    local vp = g.priceVariationPercent
    if vp == nil then
        vp = usePresetDefaults and preset.priceVariationPercent
            or cfg.pricing.variationPercent
            or preset.priceVariationPercent
    end
    cfg.pricing.variationPercent = vp
    cfg.pricing.variationStrength = vp / 100.0
    cfg.pricing.variationEnabled = vp > 0

    if g.priceVariationSeed ~= nil then
        cfg.pricing.variationSalt = g.priceVariationSeed
    end

    -- Category pricePercent overlays onto Config.pricing.categoryMultipliers
    local catMults = cfg.pricing.categoryMultipliers or {}
    for catKey, rule in pairs(compiled.categories or {}) do
        if rule.mult ~= nil then
            catMults[catKey] = rule.mult
        end
    end
    cfg.pricing.categoryMultipliers = catMults

    cfg.pricingRevision = (tonumber(cfg.pricingRevision) or 0) + 1
end

function Engine.ApplyPolicy(rawPolicy, options)
    options = type(options) == "table" and options or {}
    local clean, warnings = Schema.Sanitize(rawPolicy)
    local compiled = Engine.Compile(clean)

    Engine._activePolicy = clean
    Engine._compiled = compiled
    Engine._policyRevision = Engine._policyRevision + 1
    Engine._fingerprint = compiled.fingerprint

    -- 1. Re-apply baseline Sandbox options cleanly, then layer active policy globals/categories.
    if options.skipSandboxBaseline ~= true
        and MarketSense.Config
        and type(MarketSense.Config.applySandboxOptions) == "function"
    then
        MarketSense.Config.applySandboxOptions()
    end
    overlayGlobalOntoConfig(compiled)

    -- 2. Apply non-destructive overlay into MS_MarketModifiers (never mutates built-in defaults).
    local Modifiers = MarketSense.MarketModifiers
    if Modifiers and type(Modifiers.setPolicyOverlay) == "function" then
        Modifiers.setPolicyOverlay(compiled)
    end

    -- 3. Apply non-destructive overlay into MS_RuntimeRules (merges cleanly over built-in data).
    local RuntimeRules = MarketSense.RuntimeRules
    if RuntimeRules and type(RuntimeRules.setPolicyOverlay) == "function" then
        RuntimeRules.setPolicyOverlay(compiled.rules, compiled.items, compiled.disabledMods)
    end

    -- 4. Clear RuntimeCache and refresh live catalog prices, stock, and live eligibility.
    if MarketSense.RuntimeCache and type(MarketSense.RuntimeCache.clear) == "function" then
        MarketSense.RuntimeCache.clear()
    end
    local registry = MarketSense.ItemsRegistry
    if registry and registry.state then
        registry.state.appliedPricingRevision = nil
        registry.state.knownSnapshot = nil
        if options.skipCatalogRefresh ~= true
            and type(registry.refreshCatalogPrices) == "function"
        then
            registry.refreshCatalogPrices()
        end
    end

    return true, clean, warnings
end

function Engine.ResetPolicy(options)
    return Engine.ApplyPolicy(Schema.NewEmpty(), options)
end

-- Check whether an item is blocked by policy/runtime rules (fast O(1) for sets/mods).
function Engine.IsEntryBlocked(entry)
    if type(entry) ~= "table" then return false end
    local fullType = tostring(entry.fullType or entry.item or "")
    if fullType == "" then return false end
    local rules = MarketSense.RuntimeRules
    if rules and type(rules.isWhitelisted) == "function" and rules.isWhitelisted(fullType) then
        return false
    end
    if rules and type(rules.isBlacklisted) == "function" and rules.isBlacklisted(fullType) then
        return true
    end
    local compiled = Engine.GetCompiled()
    local disabledMods = compiled and compiled.disabledMods
    if disabledMods then
        if entry.sourceModId and disabledMods[tostring(entry.sourceModId)] then return true end
        if entry.moduleName and disabledMods[tostring(entry.moduleName)] then return true end
    end
    return false
end

-- Side-effect-free live preview for Economy Studio UI without mutating world state.
function Engine.PreviewEntry(entry, draftPolicy)
    if type(entry) ~= "table" then return nil end
    local prevPolicy = Engine._activePolicy
    local prevCompiled = Engine._compiled
    local prevRevision = Engine._policyRevision
    local prevFingerprint = Engine._fingerprint

    local cfg = MarketSense.ItemRuntimeConfig
    local savedPricing = cfg and MarketSense.Core.deepCopy(cfg.pricing) or nil
    local savedStock = cfg and MarketSense.Core.deepCopy(cfg.stock) or nil

    local compiled = Engine.Compile(draftPolicy)
    Engine._activePolicy = compiled.policy
    Engine._compiled = compiled
    overlayGlobalOntoConfig(compiled)

    local Modifiers = MarketSense.MarketModifiers
    local RuntimeRules = MarketSense.RuntimeRules
    if Modifiers and type(Modifiers.setPolicyOverlay) == "function" then
        Modifiers.setPolicyOverlay(compiled)
    end
    if RuntimeRules and type(RuntimeRules.setPolicyOverlay) == "function" then
        RuntimeRules.setPolicyOverlay(compiled.rules, compiled.items, compiled.disabledMods)
    end

    local previewPrice, previewSource = nil, "intrinsic-cache"
    local Pricing = MarketSense.Pricing
    if Pricing and type(Pricing.finalizeCatalogEntryPrice) == "function" then
        previewPrice, previewSource = Pricing.finalizeCatalogEntryPrice(entry)
    end
    local blocked = Engine.IsEntryBlocked(entry)

    local stockMult = tonumber(cfg and cfg.stock and cfg.stock.globalMultiplier) or 1.0
    local catRule = compiled.categories[entry.category]
    if catRule and catRule.stockMult then stockMult = stockMult * catRule.stockMult end
    local subKey = tostring(entry.category or "Misc") .. "." .. tostring(entry.subcategory or "General")
    local subRule = compiled.subcategories[subKey]
    if subRule and subRule.stockMult then stockMult = stockMult * subRule.stockMult end
    local modRule = compiled.mods[entry.sourceModId] or compiled.mods[entry.moduleName]
    if modRule and modRule.stockMult then stockMult = stockMult * modRule.stockMult end

    local baseStock = entry.baseStock or entry.stock or { min = 0, max = 0 }
    local stockCap = tonumber(cfg and cfg.stock and cfg.stock.maxCap) or 100
    local itemOverride = compiled.items[entry.fullType]
    local outMin, outMax
    if itemOverride and type(itemOverride.stock) == "table" then
        outMin = itemOverride.stock.min ~= nil and itemOverride.stock.min or baseStock.min
        outMax = itemOverride.stock.max ~= nil and itemOverride.stock.max or baseStock.max
    else
        outMax = math.min(stockCap, math.max(0, math.floor((tonumber(baseStock.max) or 0) * stockMult + 0.5)))
        outMin = math.min(outMax, math.max(0, math.floor((tonumber(baseStock.min) or 0) * stockMult + 0.5)))
    end

    -- Restore exact previous live state without touching revisions or caches.
    Engine._activePolicy = prevPolicy
    Engine._compiled = prevCompiled
    Engine._policyRevision = prevRevision
    Engine._fingerprint = prevFingerprint
    if cfg and savedPricing then cfg.pricing = savedPricing end
    if cfg and savedStock then cfg.stock = savedStock end
    if Modifiers and type(Modifiers.setPolicyOverlay) == "function" then
        Modifiers.setPolicyOverlay(prevCompiled)
    end
    if RuntimeRules and type(RuntimeRules.setPolicyOverlay) == "function" then
        RuntimeRules.setPolicyOverlay(
            prevCompiled and prevCompiled.rules or nil,
            prevCompiled and prevCompiled.items or nil,
            prevCompiled and prevCompiled.disabledMods or nil
        )
    end

    return {
        price = previewPrice or entry.price or 1,
        pricingSource = previewSource,
        stock = { min = outMin, max = outMax },
        blocked = blocked == true,
    }
end

return Engine
