-- Pure Lua UI model for the MarketSense Economy Studio.
-- Owns draft policy state, dynamic catalog discovery (categories, subcategories,
-- tags/descriptors, loaded mods), live side-effect-free previews, preset I/O,
-- and clipboard MS1 share-code import/export. Kahlua2-safe Lua 5.1.

require "MarketSense/MS_PublicAPI"

local PC_Util = require "PsychopatzCore/Collections/PC_Util"
local PolicySchema = require "MarketSense/Policy/MS_PolicySchema"
local PolicyStore = require "MarketSense/Policy/MS_PolicyStore"
local PolicyEngine = require "MarketSense/Policy/MS_PolicyEngine"
local PolicyClient = require "MarketSense/MS_PolicyClient"
local ModifiersData = require "MarketSense/Pricing/MS_MarketModifiers_Data"

MarketSense = MarketSense or {}
MarketSense.EconomyStudioModel = MarketSense.EconomyStudioModel or {}

local Model = MarketSense.EconomyStudioModel
Model.__index = Model

local CATEGORY_ORDER = {
    Food = 1, Beverage = 2, Liquid = 3, Medical = 4, Weapon = 5,
    Tool = 6, Clothing = 7, Container = 8, Electronics = 9,
    Literature = 10, Resource = 11, Building = 12, Misc = 13,
}

local function _sortAsc(a, b)
    return a < b
end

local function _sortCatNodes(a, b)
    local ao = CATEGORY_ORDER[a.category] or 999
    local bo = CATEGORY_ORDER[b.category] or 999
    if ao ~= bo then return ao < bo end
    if a.category ~= b.category then return a.category < b.category end
    if a.isRoot ~= b.isRoot then return a.isRoot == true end
    return tostring(a.subcategory or "") < tostring(b.subcategory or "")
end

local function _sortNameRows(a, b)
    local la = string.lower(tostring(a.label or a.key or ""))
    local lb = string.lower(tostring(b.label or b.key or ""))
    if la ~= lb then return la < lb end
    return tostring(a.key or "") < tostring(b.key or "")
end

local function trim(value)
    return (string.gsub(tostring(value or ""), "^%s*(.-)%s*$", "%1"))
end

local function activeModSet()
    local set = { Vanilla = true, Base = true }
    if type(getActivatedMods) == "function" then
        local mods = getActivatedMods()
        if mods and type(mods.size) == "function" and type(mods.get) == "function" then
            for i = 0, mods:size() - 1 do
                local id = tostring(mods:get(i) or "")
                if id ~= "" then set[id] = true end
            end
        elseif type(mods) == "table" then
            for _, id in ipairs(mods) do
                if tostring(id or "") ~= "" then set[tostring(id)] = true end
            end
        end
    end
    return set
end

local function catalogItemsMap()
    local reg = MarketSense and MarketSense.ItemsRegistry
    local cat = reg and reg.state and reg.state.catalog
    if type(cat) == "table" and type(cat.items) == "table" then
        return cat.items
    end
    return {}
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

-- Cascading preset selection: updates all 5 global economy sliders to match
-- the chosen preset immediately so every slider, preview, and diff stays in sync.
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
    -- Materialize current preset values before changing one slider so other sliders
    -- keep their visible preset positions instead of snapping back to 100%.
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

local function listHas(list, value)
    for i = 1, #(list or {}) do
        if list[i] == value then return i end
    end
    return nil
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

-- ============================================================================
-- Dynamic Catalog Discovery for Tabs 2, 3, 4, 5 (Works with ANY Mod)
-- ============================================================================

function Model:getCategoryNodes()
    local items = catalogItemsMap()
    local roots, subs = {}, {}
    for _, cat in ipairs(PolicySchema.ROOT_CATEGORIES) do
        roots[cat] = {
            key = cat, category = cat, subcategory = nil, isRoot = true,
            label = cat, count = 0, samples = {},
        }
    end
    for fullType, entry in pairs(items) do
        local cat = tostring(entry.category or "Misc")
        local sub = tostring(entry.subcategory or "General")
        local root = roots[cat]
        if not root then
            root = { key = cat, category = cat, subcategory = nil, isRoot = true, label = cat, count = 0, samples = {} }
            roots[cat] = root
        end
        root.count = root.count + 1
        if #root.samples < 4 then root.samples[#root.samples + 1] = fullType end

        local subKey = cat .. "." .. sub
        local subNode = subs[subKey]
        if not subNode then
            subNode = {
                key = subKey, category = cat, subcategory = sub, isRoot = false,
                label = "  -> " .. sub, count = 0, samples = {},
            }
            subs[subKey] = subNode
        end
        subNode.count = subNode.count + 1
        if #subNode.samples < 4 then subNode.samples[#subNode.samples + 1] = fullType end
    end
    for subKey in pairs(self.draft.subcategories or {}) do
        if not subs[subKey] then
            local c, s = string.match(subKey, "^([^%.]+)%.(.+)$")
            if c and s then
                subs[subKey] = { key = subKey, category = c, subcategory = s, isRoot = false, label = "  -> " .. s, count = 0, samples = {} }
            end
        end
    end

    local out = {}
    for _, n in pairs(roots) do
        n.modified = self.draft.categories[n.key] ~= nil
        out[#out + 1] = n
    end
    for _, n in pairs(subs) do
        n.modified = self.draft.subcategories[n.key] ~= nil
        out[#out + 1] = n
    end
    PC_Util.sort(out, _sortCatNodes)
    return out
end

function Model:getTagAndModEntries(filterKind, query)
    filterKind = filterKind or "rarity_quality"
    local q = string.lower(trim(query or ""))
    local items = catalogItemsMap()
    local rows = {}

    if filterKind == "mods" then
        local modsMap = {}
        local loaded = activeModSet()
        for modId in pairs(loaded) do
            modsMap[modId] = { key = modId, label = modId, kind = "mod", count = 0, samples = {}, loaded = true }
        end
        for fullType, entry in pairs(items) do
            local modId = tostring(entry.sourceModId or entry.moduleName or "Vanilla")
            if modId ~= "" then
                local m = modsMap[modId]
                if not m then
                    m = { key = modId, label = modId, kind = "mod", count = 0, samples = {}, loaded = true }
                    modsMap[modId] = m
                end
                m.count = m.count + 1
                if #m.samples < 4 then m.samples[#m.samples + 1] = fullType end
            end
        end
        for modId in pairs(self.draft.mods or {}) do
            if not modsMap[modId] then
                modsMap[modId] = { key = modId, label = modId .. " [Not Loaded]", kind = "mod", count = 0, samples = {}, loaded = false }
            end
        end
        for _, m in pairs(modsMap) do
            m.modified = self.draft.mods[m.key] ~= nil
            if q == "" or string.find(string.lower(m.label), q, 1, true) then
                rows[#rows + 1] = m
            end
        end
        PC_Util.sort(rows, _sortNameRows)
        return rows
    end

    local tagMap = {}
    local function ensureTag(tag)
        local isRQ = string.sub(tag, 1, 7) == "Rarity." or string.sub(tag, 1, 8) == "Quality."
        if filterKind == "rarity_quality" and not isRQ then return nil end
        if filterKind == "themes_tags" and isRQ then return nil end
        local row = tagMap[tag]
        if not row then
            row = { key = tag, label = tag, kind = "tag", count = 0, samples = {} }
            tagMap[tag] = row
        end
        return row
    end

    for tag in pairs(ModifiersData.tagModifiers or {}) do ensureTag(tag) end
    for tag in pairs(self.draft.tags or {}) do ensureTag(tag) end
    for fullType, entry in pairs(items) do
        local list = entry.expandedTags or entry.tags or {}
        for i = 1, #list do
            local row = ensureTag(tostring(list[i]))
            if row then
                row.count = row.count + 1
                if #row.samples < 4 then row.samples[#row.samples + 1] = fullType end
            end
        end
    end

    for _, row in pairs(tagMap) do
        row.modified = self.draft.tags[row.key] ~= nil
        if q == "" or string.find(string.lower(row.label), q, 1, true) then
            rows[#rows + 1] = row
        end
    end
    PC_Util.sort(rows, _sortNameRows)
    return rows
end

function Model:previewItem(fullType)
    local items = catalogItemsMap()
    local entry = items[fullType]
    if not entry then return nil end
    local preview = PolicyEngine.PreviewEntry(entry, self.draft)
    return {
        fullType = fullType,
        currentPrice = tonumber(entry.price) or 0,
        previewPrice = preview and preview.price or tonumber(entry.price) or 0,
        currentStock = entry.stock or { min = 0, max = 0 },
        previewStock = preview and preview.stock or entry.stock or { min = 0, max = 0 },
        blocked = preview and preview.blocked == true or false,
    }
end

function Model:previewSamples(sampleKeys)
    local out = {}
    for i = 1, math.min(4, #(sampleKeys or {})) do
        local snap = self:previewItem(sampleKeys[i])
        if snap then out[#out + 1] = snap end
    end
    return out
end

function Model:getDiffSummary()
    return PolicySchema.DiffSummary(self.draft, catalogItemsMap(), activeModSet())
end

-- ============================================================================
-- Presets, Clipboard Share Code & Apply/Stage Actions
-- ============================================================================

function Model:listPresets()
    return PolicyStore.ListPresets()
end

function Model:savePreset(name)
    local ok, slugOrErr, saved = PolicyStore.SavePreset(name, self.draft)
    if ok then
        self.draft = saved
        self.statusMessage = "Saved preset: " .. tostring(saved.meta and saved.meta.name or slugOrErr)
    else
        self.statusMessage = "Save failed: " .. tostring(slugOrErr)
    end
    return ok, slugOrErr
end

function Model:loadPreset(slugOrName)
    if not self.canEdit then return false, "read_only" end
    local loaded, err = PolicyStore.LoadPreset(slugOrName)
    if not loaded then
        self.statusMessage = "Load failed: " .. tostring(err)
        return false, err
    end
    self.draft = loaded
    self.statusMessage = "Loaded preset: " .. tostring(loaded.meta and loaded.meta.name or slugOrName)
    return true, loaded
end

function Model:deletePreset(slugOrName)
    local ok, err = PolicyStore.DeletePreset(slugOrName)
    self.statusMessage = ok and ("Deleted preset: " .. tostring(slugOrName)) or ("Delete failed: " .. tostring(err))
    return ok, err
end

function Model:exportShareCode()
    return PolicySchema.EncodeShareCode(self.draft)
end

function Model:copyShareCodeToClipboard()
    local code, err = self:exportShareCode()
    if not code then
        self.statusMessage = "Export failed: " .. tostring(err)
        return false, err
    end
    if Clipboard and type(Clipboard.setClipboard) == "function" then
        Clipboard.setClipboard(code)
        self.statusMessage = "Copied MS1 share code (" .. tostring(#code) .. " chars) to clipboard."
        return true, code
    end
    self.statusMessage = "Share code ready (" .. tostring(#code) .. " chars)."
    return true, code
end

function Model:importShareCode(rawCode)
    if not self.canEdit then return false, "read_only" end
    local decoded, err, warnings = PolicySchema.DecodeShareCode(rawCode)
    if not decoded then
        self.statusMessage = "Import rejected: " .. tostring(err)
        return false, err
    end
    self.draft = decoded
    self.lastWarnings = warnings or {}
    local _, counts = self:getDiffSummary()
    self.statusMessage = "Imported '" .. tostring(decoded.meta and decoded.meta.name or "Preset")
        .. "' (dormant=" .. tostring(counts.dormant or 0) .. "). Click Apply to activate."
    return true, decoded, warnings
end

function Model:pasteShareCodeFromClipboard()
    if not Clipboard or type(Clipboard.getClipboard) ~= "function" then
        self.statusMessage = "Clipboard API unavailable; paste into the box instead."
        return false, "clipboard_unavailable"
    end
    local text = Clipboard.getClipboard()
    return self:importShareCode(text)
end

function Model:applyDraft()
    if not self.canEdit then
        self.statusMessage = "Admin permissions required to edit live MP economy."
        return false, "admin_required"
    end
    local ok, err = PolicyClient.SubmitApply(self.draft, {
        preGame = self.mode == "pregame",
    })
    if ok then
        self.baselineFingerprint = PolicySchema.Fingerprint(self.draft)
        self.statusMessage = self.mode == "pregame"
            and "Staged for new world! Will activate automatically on world start."
            or "Applied Economy Policy live to world."
    else
        self.statusMessage = "Apply failed: " .. tostring(err)
    end
    return ok, err
end

return Model
