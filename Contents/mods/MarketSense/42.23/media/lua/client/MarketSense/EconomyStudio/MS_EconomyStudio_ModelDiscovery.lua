-- Dynamic catalog discovery and preview helpers for MarketSense EconomyStudioModel.
local PC_Util = require "PsychopatzCore/Collections/PC_Util"
local PolicySchema = require "MarketSense/Policy/MS_PolicySchema"
local PolicyEngine = require "MarketSense/Policy/MS_PolicyEngine"
local ModifiersData = require "MarketSense/Pricing/MS_MarketModifiers_Data"

local CATEGORY_ORDER = {
    Food = 1, Beverage = 2, Liquid = 3, Medical = 4, Weapon = 5,
    Tool = 6, Clothing = 7, Container = 8, Electronics = 9,
    Literature = 10, Resource = 11, Building = 12, Misc = 13,
}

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

local trim = PC_Util.trim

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

local Discovery = {}

function Discovery.attach(Model)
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
            local isAxis = string.sub(tag, 1, 7) == "Rarity."
                or string.sub(tag, 1, 6) == "Craft."
                or string.sub(tag, 1, 6) == "Trade."
                or string.sub(tag, 1, 5) == "Tier."
            if filterKind == "rarity_quality" and not isAxis then return nil end
            if filterKind == "themes_tags" and isAxis then return nil end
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
end

return Discovery
