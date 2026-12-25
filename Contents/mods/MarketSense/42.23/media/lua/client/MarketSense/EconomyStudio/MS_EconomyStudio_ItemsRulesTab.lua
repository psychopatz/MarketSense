-- Tab 4: Unified Item Catalog, Per-Item Overrides (with Slider) & Live Whitelist/Blacklist.

local PC_Util = require "PsychopatzCore/Collections/PC_Util"
require "ISUI/ISComboBox"
require "PsychopatzCore/UI/PsychopatzUI"
require "PsychopatzCore/UI/Components/PsychopatzSlider"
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
local buildOriginOptions = Presentation.buildOriginOptions
local matchesOriginSelection = Presentation.matchesOriginSelection
local parseSearchQuery = Presentation.parseSearchQuery
local matchesSearchQuery = Presentation.matchesSearchQuery
local buildModHealthStrip = Presentation.buildModHealthStrip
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
        originOptions = {},
        originSelection = nil,
        modHealthStrip = nil,
        selectedItem = nil,
        selectedPreview = nil,
        _syncing = false,
    }, ItemsRulesTab)

    self.search = UI.CreateSearchEntry(panel, {
        width = 200, height = 26, clearButton = true,
        onTextChange = function() self:refreshVisibleItems() end,
    })
    self.originCombo = ISComboBox:new(0, 0, 150, 26, self, function(target)
        local idx = target.originCombo and target.originCombo.selected or 1
        target.originSelection = target.originOptions[idx] or target.originOptions[1]
        target:refreshVisibleItems()
    end)
    self.originCombo:initialise()
    self.originCombo:instantiate()
    panel:addChild(self.originCombo)

    self.filterCombo = ISComboBox:new(0, 0, 150, 26, self, function(target)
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

    self.exactPriceEntry = UI.CreateTextEntry(panel, {
        width = 95, height = 24, numbersOnly = true, text = "",
        onTextChange = function()
            if not self._syncing then self:commitItemOverride() end
        end,
    })
    self.priceSlider = UI.CreateSlider(panel, {
        id = "item_price_slider", min = 10, max = 500, step = 5, value = 100,
        onChange = function(_, v)
            if self._syncing then return end
            self._syncing = true
            self.pricePctEntry:setText(tostring(math.floor(v + 0.5)))
            self._syncing = false
            self:commitItemOverride()
        end,
    })
    self.pricePctEntry = UI.CreateTextEntry(panel, {
        width = 54, height = 24, numbersOnly = true, text = "100",
        onTextChange = function()
            if self._syncing then return end
            local v = tonumber(self.pricePctEntry:getText())
            if v then
                self._syncing = true
                self.priceSlider:setValue(v, true)
                self._syncing = false
                self:commitItemOverride()
            end
        end,
    })
    self.addEntry = UI.CreateTextEntry(panel, {
        width = 95, height = 24, text = "0",
        onTextChange = function()
            if not self._syncing then self:commitItemOverride() end
        end,
    })
    self.minPriceEntry = UI.CreateTextEntry(panel, {
        width = 95, height = 24, numbersOnly = true, text = "",
        onTextChange = function()
            if not self._syncing then self:commitItemOverride() end
        end,
    })
    self.stockMinEntry = UI.CreateTextEntry(panel, {
        width = 62, height = 24, numbersOnly = true, text = "",
        onTextChange = function()
            if not self._syncing then self:commitItemOverride() end
        end,
    })
    self.stockMaxEntry = UI.CreateTextEntry(panel, {
        width = 62, height = 24, numbersOnly = true, text = "",
        onTextChange = function()
            if not self._syncing then self:commitItemOverride() end
        end,
    })

    self.clearItemBtn = UI.CreateButton(panel, {
        id = "clear_item_override", title = "Clear Item Override", variant = "quiet",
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
        local leftW = math.floor((self:getWidth() - pad * 3) * 0.54)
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
        self:drawText("Exact Price Override ($):", rx, fy + 3, text.r, text.g, text.b, text.a, UIFont.Small); fy = fy + 32
        self:drawText("Price Multiplier:", rx, fy + 3, text.r, text.g, text.b, text.a, UIFont.Small)
        self:drawText("%", rx + rw - 12, fy + 3, muted.r, muted.g, muted.b, muted.a, UIFont.Small); fy = fy + 34
        self:drawText("Flat Offset (+/- $):", rx, fy + 3, text.r, text.g, text.b, text.a, UIFont.Small); fy = fy + 30
        self:drawText("Min Price Floor ($):", rx, fy + 3, text.r, text.g, text.b, text.a, UIFont.Small); fy = fy + 30
        self:drawText("Stock Override (Min / Max):", rx, fy + 3, text.r, text.g, text.b, text.a, UIFont.Small)

        local patY = self:getHeight() - 86
        UI.DrawSectionTitle(self, "Lua Pattern Rules (e.g. ^Base%.Debug)", rx, patY - 22, rw)

        if tab.modHealthStrip then
            self:drawText(
                Layout.Ellipsize(tab.modHealthStrip, UIFont.Small, leftW),
                pad, 39, muted.r, muted.g, muted.b, muted.a, UIFont.Small
            )
        end
    end

    return self
end

function ItemsRulesTab:layout(x, y, w, h)
    Layout.SetBounds(self.panel, x, y, w, h)
    local pad = 12
    local leftW = math.floor((w - pad * 3) * 0.54)
    local rx = pad * 2 + leftW
    local rw = w - rx - pad

    local originW = math.min(150, math.floor(leftW * 0.30))
    local comboW = math.min(150, math.floor(leftW * 0.30))
    local searchW = math.max(90, leftW - originW - comboW - 12)
    Layout.SetBounds(self.search, pad, 10, searchW, 26)
    Layout.SetBounds(self.originCombo, pad + searchW + 6, 10, originW, 26)
    Layout.SetBounds(self.filterCombo, pad + searchW + originW + 12, 10, comboW, 26)
    local listTop = self.modHealthStrip and 58 or 42
    Layout.SetBounds(self.itemList, pad, listTop, leftW, math.max(120, h - listTop - 12))

    local fy = 86
    Layout.SetBounds(self.exactPriceEntry, rx + rw - 96, fy, 96, 24); fy = fy + 32

    local labelW = 115
    local boxW = 54
    local sliderW = math.max(70, rw - labelW - boxW - 22)
    Layout.SetBounds(self.priceSlider, rx + labelW, fy, sliderW, 24)
    Layout.SetBounds(self.pricePctEntry, rx + rw - boxW - 16, fy, boxW, 24); fy = fy + 34

    Layout.SetBounds(self.addEntry, rx + rw - 96, fy, 96, 24); fy = fy + 30
    Layout.SetBounds(self.minPriceEntry, rx + rw - 96, fy, 96, 24); fy = fy + 30
    Layout.SetBounds(self.stockMinEntry, rx + rw - 134, fy, 62, 24)
    Layout.SetBounds(self.stockMaxEntry, rx + rw - 66, fy, 66, 24); fy = fy + 34

    local halfW = math.floor((rw - 8) / 2)
    Layout.SetBounds(self.blacklistBtn, rx, fy, halfW, 26)
    Layout.SetBounds(self.whitelistBtn, rx + halfW + 8, fy, halfW, 26); fy = fy + 32
    Layout.SetBounds(self.clearItemBtn, rx, fy, rw, 26)

    local patY = h - 82
    Layout.SetBounds(self.patternEntry, rx, patY, rw, 24)
    Layout.SetBounds(self.addBlPatternBtn, rx, patY + 30, halfW, 26)
    Layout.SetBounds(self.addWlPatternBtn, rx + halfW + 8, patY + 30, halfW, 26)
end

function ItemsRulesTab:selectItem(row)
    self.selectedItem = row
    local model = self.owner.model
    if not model or not row then
        self.selectedPreview = nil
        return
    end
    local rule = model.draft.items[row.fullType]
    self._syncing = true
    local pct = rule and rule.mult and math.floor(rule.mult * 100 + 0.5) or 100
    self.exactPriceEntry:setText(rule and rule.price and tostring(rule.price) or "")
    self.priceSlider:setValue(pct, true)
    self.pricePctEntry:setText(tostring(pct))
    self.addEntry:setText(tostring(rule and rule.add or 0))
    self.minPriceEntry:setText(rule and rule.minPrice and tostring(rule.minPrice) or "")
    self.stockMinEntry:setText(rule and rule.stockMin and tostring(rule.stockMin) or "")
    self.stockMaxEntry:setText(rule and rule.stockMax and tostring(rule.stockMax) or "")
    self._syncing = false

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
    self.selectedPreview = model:previewItem(row.fullType)
    self.owner:onDraftMutated()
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
                leaf = tostring(entry.leaf or entry.primary or "General"),
                primary = tostring(entry.primary or entry.category or "Misc"),
                origin = tostring(entry.origin or entry.sourceModId or entry.moduleName or "Vanilla"),
                sourceModId = tostring(entry.sourceModId or entry.origin or "Vanilla"),
                sourceModName = tostring(entry.sourceModName or entry.origin or "Vanilla"),
                moduleName = tostring(entry.moduleName or ""),
                price = tonumber(entry.price) or 0,
                stock = entry.stock or { min = 0, max = 0 },
                availability = entry.availability,
                tags = entry.tags or {},
                expandedTags = entry.expandedTags or entry.tags or {},
            }
            row.categoryPath = categoryPath(row)
            row.displayTags = displayTags(row)
            row.searchText = rowSearchText(row)
            self.allItems[#self.allItems + 1] = row
        end
    end
    PC_Util.sort(self.allItems, compareCatalogRows)

    self.originOptions = buildOriginOptions(self.allItems)
    self.originCombo:clear()
    for i = 1, #self.originOptions do
        self.originCombo:addOption(self.originOptions[i].label)
    end
    self.originSelection = self.originOptions[1]
    self.originCombo.selected = 1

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
    local rawQuery = self.search and self.search:getText() or ""
    local parsedQuery = parseSearchQuery(rawQuery)
    local filter = self.filterSelection
    local originSel = self.originSelection
    local visible = {}
    for i = 1, #self.allItems do
        local row = self.allItems[i]
        if matchesOriginSelection(row, originSel)
            and matchesFilter(row, filter)
            and matchesSearchQuery(row, parsedQuery, row.searchText or "")
        then
            visible[#visible + 1] = row
        end
    end
    self.visibleItems = visible
    local prevStrip = self.modHealthStrip
    self.modHealthStrip = buildModHealthStrip(visible, originSel, parsedQuery)
    if (prevStrip == nil) ~= (self.modHealthStrip == nil) and self.panel then
        self:layout(self.panel:getX(), self.panel:getY(), self.panel:getWidth(), self.panel:getHeight())
    end
    self.itemList:setItems(visible)
end

function ItemsRulesTab:refresh()
    local curRev = MarketSense and type(MarketSense.GetCatalogRevision) == "function"
        and MarketSense.GetCatalogRevision() or 0
    if #self.allItems == 0 or self._catalogRevision ~= curRev then
        self:rebuildCatalog()
        self._catalogRevision = curRev
    elseif self.selectedItem then
        self:selectItem(self.selectedItem)
    end
    local editable = self.owner.model and self.owner.model.canEdit == true or false
    self.exactPriceEntry:setEditable(editable)
    self.priceSlider:setEnabled(editable)
    self.pricePctEntry:setEditable(editable)
    self.addEntry:setEditable(editable)
    self.minPriceEntry:setEditable(editable)
    self.stockMinEntry:setEditable(editable)
    self.stockMaxEntry:setEditable(editable)
    self.clearItemBtn:setEnable(editable)
    self.blacklistBtn:setEnable(editable)
    self.whitelistBtn:setEnable(editable)
    self.patternEntry:setEditable(editable)
    self.addBlPatternBtn:setEnable(editable)
    self.addWlPatternBtn:setEnable(editable)
end

return ItemsRulesTab
