-- Pure Lua UI model facade for the MarketSense Economy Studio.
require "MarketSense/MS_PublicAPI"

local PolicySchema = require "MarketSense/Policy/MS_PolicySchema"
local PolicyStore = require "MarketSense/Policy/MS_PolicyStore"
local PolicyEngine = require "MarketSense/Policy/MS_PolicyEngine"
local PolicyClient = require "MarketSense/MS_PolicyClient"
local Discovery = require "MarketSense/EconomyStudio/MS_EconomyStudio_ModelDiscovery"
local Actions = require "MarketSense/EconomyStudio/MS_EconomyStudio_ModelActions"

MarketSense = MarketSense or {}
MarketSense.EconomyStudioModel = MarketSense.EconomyStudioModel or {}

local Model = MarketSense.EconomyStudioModel
Model.__index = Model

local function trim(value)
    return (string.gsub(tostring(value or ""), "^%s*(.-)%s*$", "%1"))
end

local function listHas(list, value)
    for i = 1, #(list or {}) do
        if list[i] == value then return i end
    end
    return nil
end

function Model.New(options)
    options = type(options) == "table" and options or {}
    local mode = options.mode == "pregame" and "pregame" or "live"
    local sourcePolicy
    if mode == "pregame" then
        sourcePolicy = PolicyStore.LoadPending() or PolicyEngine.GetActivePolicy()
    else
        sourcePolicy = PolicyEngine.GetActivePolicy()
    end
    local clean = PolicySchema.Sanitize(sourcePolicy)
    if options.initialPresetId ~= nil and PolicySchema.IsEmpty(clean) then
        local presetId = tonumber(options.initialPresetId) or 1
        if presetId >= 1 and presetId <= 4 and presetId ~= 1 then
            local profile = PolicySchema.GetPresetProfile(presetId)
            clean.global.economyPreset = presetId
            if presetId ~= 4 then
                clean.global.globalPricePercent = profile.globalPricePercent
                clean.global.globalStockPercent = profile.globalStockPercent
                clean.global.rareItemPremiumPercent = profile.rareItemPremiumPercent
                clean.global.usedConditionImpactPercent = profile.usedConditionImpactPercent
                clean.global.priceVariationPercent = profile.priceVariationPercent
            end
            clean = PolicySchema.Sanitize(clean)
        end
    end
    local self = setmetatable({
        mode = mode,
        canEdit = mode == "pregame" or PolicyClient.CanEditLiveWorld() == true,
        draft = clean,
        baselineFingerprint = PolicySchema.Fingerprint(clean),
        statusMessage = "",
        lastWarnings = {},
    }, Model)
    return self
end

function Model:reloadFromActive()
    local src = self.mode == "pregame"
        and (PolicyStore.LoadPending() or PolicyEngine.GetActivePolicy())
        or PolicyEngine.GetActivePolicy()
    self.draft = PolicySchema.Sanitize(src)
    self.baselineFingerprint = PolicySchema.Fingerprint(self.draft)
    self.canEdit = self.mode == "pregame" or PolicyClient.CanEditLiveWorld() == true
    return true
end

function Model:isDirty()
    return PolicySchema.Fingerprint(self.draft) ~= self.baselineFingerprint
end

function Model:getDraft()
    return self.draft
end

function Model:getEffectiveGlobal(field, fallback)
    local g = self.draft.global or {}
    if g[field] ~= nil then return g[field] end
    local presetId = g.economyPreset
    if presetId ~= nil then
        local profile = PolicySchema.GetPresetProfile(presetId)
        if profile[field] ~= nil then return profile[field] end
    end
    local cfg = MarketSense and MarketSense.ItemRuntimeConfig
    if field == "economyPreset" then return (cfg and cfg.pricing and cfg.pricing.economyPreset) or fallback or 1 end
    if field == "globalPricePercent" then return (cfg and cfg.pricing and cfg.pricing.globalPricePercent) or fallback or 100 end
    if field == "globalStockPercent" then return (cfg and cfg.stock and cfg.stock.globalStockPercent) or fallback or 100 end
    if field == "rareItemPremiumPercent" then return (cfg and cfg.pricing and cfg.pricing.rareItemPremiumPercent) or fallback or 100 end
    if field == "usedConditionImpactPercent" then return (cfg and cfg.pricing and cfg.pricing.usedConditionImpactPercent) or fallback or 100 end
    if field == "priceVariationPercent" then return (cfg and cfg.pricing and cfg.pricing.variationPercent) or fallback or 8 end
    if field == "priceVariationSeed" then return (cfg and cfg.pricing and cfg.pricing.variationSalt) or fallback or 1 end
    return fallback
end

-- Cascading preset selection updates all 5 sliders so UI/preview/diff stay synced.
function Model:applyPreset(presetId)
    if not self.canEdit then return false, "read_only" end
    local id = math.max(1, math.min(4, math.floor(tonumber(presetId) or 1)))
    self.draft.global = self.draft.global or {}
    if id == 4 then
        self.draft.global.economyPreset = 4
    else
        local profile = PolicySchema.GetPresetProfile(id)
        self.draft.global.economyPreset = id
        self.draft.global.globalPricePercent = profile.globalPricePercent
        self.draft.global.globalStockPercent = profile.globalStockPercent
        self.draft.global.rareItemPremiumPercent = profile.rareItemPremiumPercent
        self.draft.global.usedConditionImpactPercent = profile.usedConditionImpactPercent
        self.draft.global.priceVariationPercent = profile.priceVariationPercent
    end
    self.draft = PolicySchema.Sanitize(self.draft)
    local profile = PolicySchema.GetPresetProfile(id)
    self.statusMessage = "Selected preset: " .. tostring(profile.name)
    return true
end

function Model:setGlobal(field, value)
    if not self.canEdit then return false, "read_only" end
    if field == "economyPreset" then
        return self:applyPreset(value)
    end
    self.draft.global = self.draft.global or {}
    -- Materialize preset values before mutating one slider so others keep positions.
    if self.draft.global.economyPreset ~= nil and self.draft.global.economyPreset ~= 4 then
        local curProfile = PolicySchema.GetPresetProfile(self.draft.global.economyPreset)
        if self.draft.global.globalPricePercent == nil then self.draft.global.globalPricePercent = curProfile.globalPricePercent end
        if self.draft.global.globalStockPercent == nil then self.draft.global.globalStockPercent = curProfile.globalStockPercent end
        if self.draft.global.rareItemPremiumPercent == nil then self.draft.global.rareItemPremiumPercent = curProfile.rareItemPremiumPercent end
        if self.draft.global.usedConditionImpactPercent == nil then self.draft.global.usedConditionImpactPercent = curProfile.usedConditionImpactPercent end
        if self.draft.global.priceVariationPercent == nil then self.draft.global.priceVariationPercent = curProfile.priceVariationPercent end
    end
    self.draft.global[field] = value
    if field ~= "priceVariationSeed" then
        self.draft.global.economyPreset = PolicySchema.MatchBuiltInPreset(self.draft.global)
    end
    self.draft = PolicySchema.Sanitize(self.draft)
    return true
end

function Model:setMeta(name, description, author)
    if not self.canEdit then return false, "read_only" end
    self.draft.meta = self.draft.meta or {}
    if name ~= nil then self.draft.meta.name = trim(name) end
    if description ~= nil then self.draft.meta.description = trim(description) end
    if author ~= nil then self.draft.meta.author = trim(author) end
    self.draft = PolicySchema.Sanitize(self.draft)
    return true
end

function Model:setCategoryRule(category, rule)
    if not self.canEdit then return false, "read_only" end
    category = trim(category)
    if category == "" then return false, "invalid_category" end
    self.draft.categories[category] = rule
    self.draft = PolicySchema.Sanitize(self.draft)
    return true
end

function Model:setSubcategoryRule(subKey, rule)
    if not self.canEdit then return false, "read_only" end
    subKey = trim(subKey)
    if subKey == "" then return false, "invalid_subcategory" end
    self.draft.subcategories[subKey] = rule
    self.draft = PolicySchema.Sanitize(self.draft)
    return true
end

function Model:setTagRule(tagKey, rule)
    if not self.canEdit then return false, "read_only" end
    tagKey = trim(tagKey)
    if tagKey == "" then return false, "invalid_tag" end
    self.draft.tags[tagKey] = rule
    self.draft = PolicySchema.Sanitize(self.draft)
    return true
end

function Model:setModRule(modId, rule)
    if not self.canEdit then return false, "read_only" end
    modId = trim(modId)
    if modId == "" then return false, "invalid_mod" end
    self.draft.mods[modId] = rule
    self.draft = PolicySchema.Sanitize(self.draft)
    return true
end

function Model:setItemRule(fullType, rule)
    if not self.canEdit then return false, "read_only" end
    fullType = trim(fullType)
    if fullType == "" then return false, "invalid_item" end
    self.draft.items[fullType] = rule
    self.draft = PolicySchema.Sanitize(self.draft)
    return true
end

function Model:isItemBlacklisted(fullType)
    return listHas(self.draft.rules.blacklist, fullType) ~= nil
end

function Model:isItemWhitelisted(fullType)
    return listHas(self.draft.rules.whitelist, fullType) ~= nil
end

function Model:toggleBlacklist(fullType)
    if not self.canEdit then return false, "read_only" end
    fullType = trim(fullType)
    if fullType == "" then return false, "invalid_item" end
    local bl = self.draft.rules.blacklist
    local idx = listHas(bl, fullType)
    if idx then
        table.remove(bl, idx)
    else
        bl[#bl + 1] = fullType
        local wIdx = listHas(self.draft.rules.whitelist, fullType)
        if wIdx then table.remove(self.draft.rules.whitelist, wIdx) end
    end
    self.draft = PolicySchema.Sanitize(self.draft)
    return true, listHas(self.draft.rules.blacklist, fullType) ~= nil
end

function Model:toggleWhitelist(fullType)
    if not self.canEdit then return false, "read_only" end
    fullType = trim(fullType)
    if fullType == "" then return false, "invalid_item" end
    local wl = self.draft.rules.whitelist
    local idx = listHas(wl, fullType)
    if idx then
        table.remove(wl, idx)
    else
        wl[#wl + 1] = fullType
        local bIdx = listHas(self.draft.rules.blacklist, fullType)
        if bIdx then table.remove(self.draft.rules.blacklist, bIdx) end
    end
    self.draft = PolicySchema.Sanitize(self.draft)
    return true, listHas(self.draft.rules.whitelist, fullType) ~= nil
end

function Model:addPattern(kind, pattern)
    if not self.canEdit then return false, "read_only" end
    local ok, cleanOrErr = PolicySchema.IsValidLuaPattern(pattern)
    if not ok then return false, cleanOrErr end
    local target = kind == "whitelist" and self.draft.rules.whitelistPatterns or self.draft.rules.blacklistPatterns
    if not listHas(target, cleanOrErr) then
        target[#target + 1] = cleanOrErr
    end
    self.draft = PolicySchema.Sanitize(self.draft)
    return true
end

function Model:removePattern(kind, pattern)
    if not self.canEdit then return false, "read_only" end
    local target = kind == "whitelist" and self.draft.rules.whitelistPatterns or self.draft.rules.blacklistPatterns
    local idx = listHas(target, pattern)
    if not idx then return false, "not_found" end
    table.remove(target, idx)
    self.draft = PolicySchema.Sanitize(self.draft)
    return true
end

function Model:revertDiffRow(row)
    if not self.canEdit or type(row) ~= "table" then return false, "read_only" end
    local sec, key = row.section, row.key
    if sec == "global" then
        if key == "economyPreset" then
            return self:applyPreset(1)
        end
        self.draft.global[key] = nil
        if key ~= "priceVariationSeed" then
            self.draft.global.economyPreset = PolicySchema.MatchBuiltInPreset(self.draft.global)
        end
    elseif sec == "categories" then
        self.draft.categories[key] = nil
    elseif sec == "subcategories" then
        self.draft.subcategories[key] = nil
    elseif sec == "tags" then
        self.draft.tags[key] = nil
    elseif sec == "mods" then
        self.draft.mods[key] = nil
    elseif sec == "items" then
        self.draft.items[key] = nil
    elseif sec == "blacklist" then
        local idx = listHas(self.draft.rules.blacklist, key)
        if idx then table.remove(self.draft.rules.blacklist, idx) end
    elseif sec == "whitelist" then
        local idx = listHas(self.draft.rules.whitelist, key)
        if idx then table.remove(self.draft.rules.whitelist, idx) end
    elseif sec == "blacklistPatterns" then
        self:removePattern("blacklist", key)
    elseif sec == "whitelistPatterns" then
        self:removePattern("whitelist", key)
    end
    self.draft = PolicySchema.Sanitize(self.draft)
    return true
end

function Model:resetDraft()
    if not self.canEdit then return false, "read_only" end
    self.draft = PolicySchema.NewEmpty({ name = "Default Economy" })
    return true
end

Discovery.attach(Model)
Actions.attach(Model)

return Model
