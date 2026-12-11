-- Tab 4: Unified Item Catalog, Per-Item Overrides & Live Whitelist/Blacklist.
-- Reuses MS_ItemCatalogDebug_Presentation so there is one single catalog UI.

require "ISUI/ISComboBox"
require "PsychopatzCore/UI/PsychopatzUI"
require "MarketSense/MS_ItemCatalogDebug_Presentation"

local UI = PsychopatzCore.UI
local Theme = UI.Theme
local Layout = UI.Layout
local Presentation = require "MarketSense/MS_ItemCatalogDebug_Presentation"

local ItemsRulesTab = {}
ItemsRulesTab.__index = ItemsRulesTab

local CATEGORY_ORDER = Presentation.CATEGORY_ORDER
local lower = Presentation.lower
local categoryPath = Presentation.categoryPath
local buildFilterOptions = Presentation.buildFilterOptions
local matchesFilter = Presentation.matchesFilter
local safeItemDisplayName = Presentation.safeItemDisplayName
local displayTags = Presentation.displayTags
local rowSearchText = Presentation.rowSearchText
local drawMarketItemRow = Presentation.drawMarketItemRow

local function compareCatalogRows(left, right)
    local leftPath = left.categoryPath or {}
    local rightPath = right.categoryPath or {}
    for index = 1, math.max(#leftPath, #rightPath) do
        local leftPart = tostring(leftPath[index] or "")
        local rightPart = tostring(rightPath[index] or "")
        if index == 1 then
            local leftOrder = CATEGORY_ORDER[leftPart] or 999
            local rightOrder = CATEGORY_ORDER[rightPart] or 999
            if leftOrder ~= rightOrder then return leftOrder < rightOrder end
        end
        if lower(leftPart) ~= lower(rightPart) then
            return lower(leftPart) < lower(rightPart)
        end
    end
    local leftName = lower(left.displayName or left.fullType)
    local rightName = lower(right.displayName or right.fullType)
    if leftName == rightName then return tostring(left.fullType) < tostring(right.fullType) end
    return leftName < rightName
end

function ItemsRulesTab.Create(parent, owner)
    local panel = UI.CreatePanel(parent)
    local self = setmetatable({
        panel = panel,
        owner = owner,
        allItems = {},
        visibleItems = {},
        filterOptions = {},
        filterSelection = nil,
        selectedItem = nil,
        selectedPreview = nil,
    }, ItemsRulesTab)

    self.search = UI.CreateSearchEntry(panel, {
        width = 200, height = 26, clearButton = true,
        onTextChange = function() self:refreshVisibleItems() end,
    })
    self.filterCombo = ISComboBox:new(0, 0, 180, 26, self, function(target)
        local idx = target.filterCombo and target.filterCombo.selected or 1
        target.filterSelection = target.filterOptions[idx] or target.filterOptions[1]
        target:refreshVisibleItems()
    end)
    self.filterCombo:initialise()
    self.filterCombo:instantiate()
    panel:addChild(self.filterCombo)

    self.itemList = UI.CreateCategorizedList(panel, {
        itemHeight = 42,
        categoryHeight = 34,
        categoryOrder = CATEGORY_ORDER,
        expandedByDefault = false,
        itemsAlreadySorted = true,
        virtualized = true,
        getCategoryPath = function(row) return row.categoryPath end,
        getItemKey = function(row) return row.fullType end,
        getItemText = function(row) return row.displayName or row.fullType end,
        drawItem = drawMarketItemRow,
        onItemSelected = function(_, row) self:selectItem(row) end,
    })

    -- Right-hand Item Override & Rule Controls
    self.exactPriceEntry = UI.CreateTextEntry(panel, { width = 95, height = 24, numbersOnly = true, text = "" })
    self.pricePctEntry = UI.CreateTextEntry(panel, { width = 95, height = 24, numbersOnly = true, text = "100" })
    self.addEntry = UI.CreateTextEntry(panel, { width = 95, height = 24, text = "0" })
    self.minPriceEntry = UI.CreateTextEntry(panel, { width = 95, height = 24, numbersOnly = true, text = "" })
    self.stockMinEntry = UI.CreateTextEntry(panel, { width = 65, height = 24, numbersOnly = true, text = "" })
    self.stockMaxEntry = UI.CreateTextEntry(panel, { width = 65, height = 24, numbersOnly = true, text = "" })

    self.saveItemBtn = UI.CreateButton(panel, {
        id = "save_item_override", title = "Set Override", variant = "primary",
        onclick = function() self:commitItemOverride() end,
    })
    self.clearItemBtn = UI.CreateButton(panel, {
        id = "clear_item_override", title = "Clear Override", variant = "quiet",
        onclick = function() self:clearItemOverride() end,
    })
    self.blacklistBtn = UI.CreateButton(panel, {
        id = "toggle_blacklist", title = "Blacklist Item", variant = "quiet",
        onclick = function()
            if not self.selectedItem then return end
            self.owner.model:toggleBlacklist(self.selectedItem.fullType)
            self.owner:onDraftMutated()
            self:selectItem(self.selectedItem)
        end,
    })
    self.whitelistBtn = UI.CreateButton(panel, {
        id = "toggle_whitelist", title = "Whitelist Item", variant = "quiet",
        onclick = function()
            if not self.selectedItem then return end
            self.owner.model:toggleWhitelist(self.selectedItem.fullType)
            self.owner:onDraftMutated()
            self:selectItem(self.selectedItem)
        end,
    })

    -- Wildcard Pattern Rules Bar
    self.patternEntry = UI.CreateTextEntry(panel, { width = 200, height = 24, text = "" })
    self.addBlPatternBtn = UI.CreateButton(panel, {
        id = "add_bl_pat", title = "+ Blacklist Pattern", variant = "quiet",
        onclick = function()
            local ok, err = self.owner.model:addPattern("blacklist", self.patternEntry:getText())
            self.owner.model.statusMessage = ok and "Added blacklist pattern." or ("Invalid pattern: " .. tostring(err))
            if ok then self.patternEntry:setText(""); self.owner:onDraftMutated() end
            self.owner:refreshChrome()
        end,
    })
    self.addWlPatternBtn = UI.CreateButton(panel, {
        id = "add_wl_pat", title = "+ Whitelist Pattern", variant = "quiet",
        onclick = function()
            local ok, err = self.owner.model:addPattern("whitelist", self.patternEntry:getText())
            self.owner.model.statusMessage = ok and "Added whitelist pattern." or ("Invalid pattern: " .. tostring(err))
            if ok then self.patternEntry:setText(""); self.owner:onDraftMutated() end
            self.owner:refreshChrome()
        end,
    })

    local tab = self
    function panel:render()
        ISPanel.render(self)
        local text = Theme.colors.text
        local muted = Theme.colors.textMuted
        local pad = 12
        local leftW = math.floor((self:getWidth() - pad * 3) * 0.56)
        local rx = pad * 2 + leftW
        local rw = self:getWidth() - rx - pad

        local row = tab.selectedItem
        local header = row and (tostring(row.displayName or row.fullType) .. " [" .. tostring(row.fullType) .. "]")
            or "Select an item to inspect or override"
        UI.DrawSectionTitle(self, Layout.Ellipsize(header, UIFont.Small, rw), rx, 8, rw)

        local y = 38
        if row and tab.selectedPreview then
            local p = tab.selectedPreview
            local statusTag = p.blocked and "  [BLACKLISTED]" or ""
            self:drawText(
                string.format("Live: $%d  ->  Draft: $%d%s", tonumber(p.currentPrice) or 0, tonumber(p.previewPrice) or 0, statusTag),
                rx, y, text.r, text.g, text.b, text.a, UIFont.Small
            )
            y = y + 20
            self:drawText(
                string.format("Category: %s / %s  |  Mod: %s", tostring(row.category), tostring(row.subcategory or "General"), tostring(row.origin or "Vanilla")),
                rx, y, muted.r, muted.g, muted.b, muted.a, UIFont.Small
            )
        else
            self:drawText("Pick any item on the left (e.g., Base.Apple) to tune price, stock, or rules.",
                rx, y, muted.r, muted.g, muted.b, muted.a, UIFont.Small)
        end

        local fy = 86
        self:drawText("Exact Price Override ($):", rx, fy + 3, text.r, text.g, text.b, text.a, UIFont.Small); fy = fy + 30
        self:drawText("Price Multiplier (%):", rx, fy + 3, text.r, text.g, text.b, text.a, UIFont.Small); fy = fy + 30
        self:drawText("Flat Offset (+/- $):", rx, fy + 3, text.r, text.g, text.b, text.a, UIFont.Small); fy = fy + 30
        self:drawText("Min Price Floor ($):", rx, fy + 3, text.r, text.g, text.b, text.a, UIFont.Small); fy = fy + 30
        self:drawText("Stock Override (Min / Max):", rx, fy + 3, text.r, text.g, text.b, text.a, UIFont.Small)

        local patY = self:getHeight() - 86
        UI.DrawSectionTitle(self, "Lua Pattern Rules (e.g. ^Base%.Debug)", rx, patY - 22, rw)
    end

    return self
end

function ItemsRulesTab:layout(x, y, w, h)
    self.panel:setX(x); self.panel:setY(y)
    self.panel:setWidth(w); self.panel:setHeight(h)
    local pad = 12
    local leftW = math.floor((w - pad * 3) * 0.56)
    local rx = pad * 2 + leftW
    local rw = w - rx - pad

    local comboW = math.min(180, math.floor(leftW * 0.38))
    self.search:setX(pad); self.search:setY(10); self.search:setWidth(math.max(100, leftW - comboW - 6)); self.search:setHeight(26)
    self.filterCombo:setX(pad + leftW - comboW); self.filterCombo:setY(10); self.filterCombo:setWidth(comboW); self.filterCombo:setHeight(26)
    self.itemList:setX(pad); self.itemList:setY(42); self.itemList:setWidth(leftW); self.itemList:setHeight(math.max(120, h - 54))

    local ex = rx + math.max(170, rw - 105)
    local fy = 86
    self.exactPriceEntry:setX(ex); self.exactPriceEntry:setY(fy); self.exactPriceEntry:setWidth(95); self.exactPriceEntry:setHeight(24); fy = fy + 30
    self.pricePctEntry:setX(ex); self.pricePctEntry:setY(fy); self.pricePctEntry:setWidth(95); self.pricePctEntry:setHeight(24); fy = fy + 30
    self.addEntry:setX(ex); self.addEntry:setY(fy); self.addEntry:setWidth(95); self.addEntry:setHeight(24); fy = fy + 30
    self.minPriceEntry:setX(ex); self.minPriceEntry:setY(fy); self.minPriceEntry:setWidth(95); self.minPriceEntry:setHeight(24); fy = fy + 30
    self.stockMinEntry:setX(ex - 42); self.stockMinEntry:setY(fy); self.stockMinEntry:setWidth(62); self.stockMinEntry:setHeight(24)
    self.stockMaxEntry:setX(ex + 28); self.stockMaxEntry:setY(fy); self.stockMaxEntry:setWidth(67); self.stockMaxEntry:setHeight(24); fy = fy + 34

    local halfW = math.floor((rw - 8) / 2)
    self.saveItemBtn:setX(rx); self.saveItemBtn:setY(fy); self.saveItemBtn:setWidth(halfW); self.saveItemBtn:setHeight(26)
    self.clearItemBtn:setX(rx + halfW + 8); self.clearItemBtn:setY(fy); self.clearItemBtn:setWidth(halfW); self.clearItemBtn:setHeight(26); fy = fy + 32
    self.blacklistBtn:setX(rx); self.blacklistBtn:setY(fy); self.blacklistBtn:setWidth(halfW); self.blacklistBtn:setHeight(26)
    self.whitelistBtn:setX(rx + halfW + 8); self.whitelistBtn:setY(fy); self.whitelistBtn:setWidth(halfW); self.whitelistBtn:setHeight(26)

    local patY = h - 82
    self.patternEntry:setX(rx); self.patternEntry:setY(patY); self.patternEntry:setWidth(rw); self.patternEntry:setHeight(24)
    self.addBlPatternBtn:setX(rx); self.addBlPatternBtn:setY(patY + 30); self.addBlPatternBtn:setWidth(halfW); self.addBlPatternBtn:setHeight(26)
    self.addWlPatternBtn:setX(rx + halfW + 8); self.addWlPatternBtn:setY(patY + 30); self.addWlPatternBtn:setWidth(halfW); self.addWlPatternBtn:setHeight(26)
end

function ItemsRulesTab:selectItem(row)
    self.selectedItem = row
    local model = self.owner.model
    if not model or not row then
        self.selectedPreview = nil
        return
    end
    local rule = model.draft.items[row.fullType]
    self.exactPriceEntry:setText(rule and rule.price and tostring(rule.price) or "")
    self.pricePctEntry:setText(rule and rule.mult and tostring(math.floor(rule.mult * 100 + 0.5)) or "100")
    self.addEntry:setText(tostring(rule and rule.add or 0))
    self.minPriceEntry:setText(rule and rule.minPrice and tostring(rule.minPrice) or "")
    self.stockMinEntry:setText(rule and rule.stockMin and tostring(rule.stockMin) or "")
    self.stockMaxEntry:setText(rule and rule.stockMax and tostring(rule.stockMax) or "")

    local isBl = model:isItemBlacklisted(row.fullType)
    local isWl = model:isItemWhitelisted(row.fullType)
    self.blacklistBtn:setTitle(isBl and "Un-Blacklist Item" or "Blacklist Item")
    UI.SetButtonVariant(self.blacklistBtn, isBl and "primary" or "quiet")
    self.whitelistBtn:setTitle(isWl and "Un-Whitelist Item" or "Whitelist Item")
    UI.SetButtonVariant(self.whitelistBtn, isWl and "success" or "quiet")
    self.selectedPreview = model:previewItem(row.fullType)
end

function ItemsRulesTab:commitItemOverride()
    local model = self.owner.model
    local row = self.selectedItem
    if not model or not row or not model.canEdit then return end
    local pct = tonumber(self.pricePctEntry:getText())
    local rule = {
        price = tonumber(self.exactPriceEntry:getText()),
        mult = (pct and pct ~= 100) and (pct / 100.0) or nil,
        add = tonumber(self.addEntry:getText()),
        minPrice = tonumber(self.minPriceEntry:getText()),
        stockMin = tonumber(self.stockMinEntry:getText()),
        stockMax = tonumber(self.stockMaxEntry:getText()),
    }
    model:setItemRule(row.fullType, rule)
    self.owner:onDraftMutated()
    self:selectItem(row)
end

function ItemsRulesTab:clearItemOverride()
    local model = self.owner.model
    local row = self.selectedItem
    if not model or not row or not model.canEdit then return end
    model:setItemRule(row.fullType, nil)
    self.owner:onDraftMutated()
    self:selectItem(row)
end

function ItemsRulesTab:rebuildCatalog()
    self.allItems = {}
    local known = MarketSense and type(MarketSense.GetAllKnownItems) == "function"
        and MarketSense.GetAllKnownItems() or {}
    for fullType, entry in pairs(known) do
        if type(entry) == "table" then
            local row = {
                fullType = fullType,
                displayName = safeItemDisplayName(fullType),
                category = tostring(entry.category or "Misc"),
                subcategory = tostring(entry.subcategory or "General"),
                primary = tostring(entry.primary or entry.category or "Misc"),
                origin = tostring(entry.sourceModId or entry.moduleName or "Vanilla"),
                price = tonumber(entry.price) or 0,
                stock = entry.stock or { min = 0, max = 0 },
                tags = entry.tags or {},
                expandedTags = entry.expandedTags or entry.tags or {},
            }
            row.categoryPath = categoryPath(row)
            row.displayTags = displayTags(row)
            row.searchText = rowSearchText(row)
            self.allItems[#self.allItems + 1] = row
        end
    end
    table.sort(self.allItems, compareCatalogRows)

    self.filterOptions = buildFilterOptions(self.allItems)
    self.filterCombo:clear()
    for i = 1, #self.filterOptions do
        self.filterCombo:addOption(self.filterOptions[i].label)
    end
    self.filterSelection = self.filterOptions[1]
    self.filterCombo.selected = 1
    self:refreshVisibleItems()
end

function ItemsRulesTab:refreshVisibleItems()
    local query = lower(self.search and self.search:getText() or "")
    local filter = self.filterSelection
    local visible = {}
    for i = 1, #self.allItems do
        local row = self.allItems[i]
        if matchesFilter(row, filter)
            and (query == "" or string.find(row.searchText or "", query, 1, true) ~= nil)
        then
            visible[#visible + 1] = row
        end
    end
    self.visibleItems = visible
    self.itemList:setItems(visible)
end

function ItemsRulesTab:refresh()
    if #self.allItems == 0 then
        self:rebuildCatalog()
    elseif self.selectedItem then
        self:selectItem(self.selectedItem)
    end
    local editable = self.owner.model and self.owner.model.canEdit == true or false
    self.exactPriceEntry:setEditable(editable)
    self.pricePctEntry:setEditable(editable)
    self.addEntry:setEditable(editable)
    self.minPriceEntry:setEditable(editable)
    self.stockMinEntry:setEditable(editable)
    self.stockMaxEntry:setEditable(editable)
    self.saveItemBtn:setEnable(editable)
    self.clearItemBtn:setEnable(editable)
    self.blacklistBtn:setEnable(editable)
    self.whitelistBtn:setEnable(editable)
    self.patternEntry:setEditable(editable)
    self.addBlPatternBtn:setEnable(editable)
    self.addWlPatternBtn:setEnable(editable)
end

return ItemsRulesTab
