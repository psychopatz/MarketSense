-- MarketSense ItemCatalogDebugWindow facade, layout, and DebugHub registration.
require "ISUI/ISComboBox"
require "MarketSense/MS_PublicAPI"
require "PsychopatzCore/UI/PsychopatzUI"
require "PsychopatzCore/UI/PsychopatzDebugHubWindow"
local Presentation = require "MarketSense/MS_ItemCatalogDebug_Presentation"
local WindowData = require "MarketSense/MS_ItemCatalogDebug_WindowData"
local WindowActions = require "MarketSense/MS_ItemCatalogDebug_WindowActions"

MarketSense = MarketSense or {}

local UI = PsychopatzCore.UI
local Layout = UI.Layout
local CATEGORY_ORDER = Presentation.CATEGORY_ORDER
local tr = Presentation.tr
local drawMarketItemRow = Presentation.drawMarketItemRow

local DETAIL_HEIGHT = 210
local DETAIL_GAP = 10

MarketSenseItemCatalogDebugWindow = PsychopatzWindow:derive(
    "MarketSenseItemCatalogDebugWindow"
)

function MarketSenseItemCatalogDebugWindow:initialise()
    PsychopatzWindow.initialise(self)
end

function MarketSenseItemCatalogDebugWindow:createChildren()
    PsychopatzWindow.createChildren(self)

    self.search = UI.CreateSearchEntry(self, {
        width = 100,
        height = 28,
        clearButton = true,
        onTextChange = function() self:queueVisibleRefresh() end,
    })

    self.filterCombo = ISComboBox:new(0, 0, 100, 28, self,
        MarketSenseItemCatalogDebugWindow.onFilterChanged)
    self.filterCombo:initialise()
    self.filterCombo:instantiate()
    self:addChild(self.filterCombo)

    self.originCombo = ISComboBox:new(0, 0, 100, 28, self,
        MarketSenseItemCatalogDebugWindow.onOriginChanged)
    self.originCombo:initialise()
    self.originCombo:instantiate()
    self:addChild(self.originCombo)

    self.collapseAllButton = UI.CreateButton(self, {
        id = "collapse",
        title = tr("UI_MarketSenseCatalog_Collapse", "Collapse all"),
        target = self,
        onclick = MarketSenseItemCatalogDebugWindow.onCollapseAll,
        variant = "quiet",
    })
    self.expandButton = UI.CreateButton(self, {
        id = "expand",
        title = tr("UI_MarketSenseCatalog_Expand", "Expand all"),
        target = self,
        onclick = MarketSenseItemCatalogDebugWindow.onExpandAll,
        variant = "quiet",
    })
    self.refreshButton = UI.CreateButton(self, {
        id = "refresh",
        title = tr("UI_MarketSenseCatalog_Refresh", "Refresh catalog"),
        target = self,
        onclick = MarketSenseItemCatalogDebugWindow.onRefreshCatalog,
        variant = "primary",
    })
    self.generateButton = UI.CreateButton(self, {
        id = "generate",
        title = tr("UI_MarketSenseCatalog_Generate", "Generate MarketSense catalog"),
        target = self,
        onclick = MarketSenseItemCatalogDebugWindow.onGenerateRuntimeItems,
        variant = "success",
    })
    self.exportParityButton = UI.CreateButton(self, {
        id = "export_parity",
        title = tr("UI_MarketSenseCatalog_ExportParity", "Export Parity Snapshot"),
        target = self,
        onclick = MarketSenseItemCatalogDebugWindow.onExportParitySnapshot,
        variant = "quiet",
    })

    self.itemList = UI.CreateCategorizedList(self, {
        itemHeight = 44,
        categoryHeight = 38,
        categoryOrder = CATEGORY_ORDER,
        expandedByDefault = true,
        itemsAlreadySorted = true,
        virtualized = true,
        getCategoryPath = function(row) return row.categoryPath end,
        getItemKey = function(row) return row.fullType end,
        getItemText = function(row) return row.displayName or row.fullType end,
        drawItem = drawMarketItemRow,
        onItemSelected = function(_, row) self:onItemSelected(row) end,
        onItemActivated = function(_, row) self:onItemActivated(row) end,
    })

    self.allItems = {}
    self.visibleItems = {}
    self.filterOptions = {}
    self.filterSelection = nil
    self.originOptions = {}
    self.originSelection = nil
    self.modHealthStrip = nil
    self.selectedItem = nil
    self.selectedDetails = nil
    self.statusText = nil
    self:requestResponsiveLayout(true)
    self:refreshCatalog()
    self:startCatalogWatch()
end

function MarketSenseItemCatalogDebugWindow:onResponsiveLayout()
    local rect = self:getContentRect({
        top = 110,
        bottom = DETAIL_HEIGHT + DETAIL_GAP,
    })
    local gap = Layout.Pixels(6, self.uiScale)
    local controlHeight = Layout.Pixels(28, self.uiScale)
    local toolbarY = rect.y - Layout.Pixels(78, self.uiScale)
    local compact = Layout.IsCompact(rect.width,
        Layout.Pixels(820, self.uiScale))
    local searchWidth
    local originWidth
    local filterWidth
    if compact then
        searchWidth = math.max(Layout.Pixels(150, self.uiScale),
            math.floor((rect.width - (gap * 2)) * 0.36))
        originWidth = math.max(Layout.Pixels(140, self.uiScale),
            math.floor((rect.width - (gap * 2)) * 0.32))
        filterWidth = math.max(Layout.Pixels(140, self.uiScale),
            rect.width - searchWidth - originWidth - (gap * 2))
    else
        searchWidth = math.max(Layout.Pixels(170, self.uiScale),
            math.floor(rect.width * 0.24))
        originWidth = math.max(Layout.Pixels(160, self.uiScale),
            math.floor(rect.width * 0.20))
        filterWidth = math.max(Layout.Pixels(170, self.uiScale),
            math.floor(rect.width * 0.20))
    end
    self.search.psychopatzPreferredWidth = searchWidth
    self.originCombo.psychopatzPreferredWidth = originWidth
    self.filterCombo.psychopatzPreferredWidth = filterWidth
    local controls = {
        self.collapseAllButton, self.expandButton, self.refreshButton,
        self.generateButton, self.exportParityButton,
    }
    local controlsX = compact and rect.x or (rect.x + searchWidth + gap + originWidth + gap + filterWidth + gap)
    local controlsY = compact and toolbarY + controlHeight + gap or toolbarY
    Layout.SetBounds(self.search, rect.x, toolbarY, searchWidth, controlHeight)
    Layout.SetBounds(self.originCombo, rect.x + searchWidth + gap, toolbarY, originWidth, controlHeight)
    Layout.SetBounds(self.filterCombo, rect.x + searchWidth + gap + originWidth + gap, toolbarY, filterWidth, controlHeight)
    Layout.Flow(controls, {
        x = controlsX,
        y = controlsY,
        width = compact and rect.width or math.max(1,
            rect.width - searchWidth - originWidth - filterWidth - (gap * 3)),
    }, { scale = self.uiScale, gap = 5, minWidth = 80 })
    Layout.SetBounds(self.itemList, rect.x, rect.y, rect.width, rect.height)
end

WindowData.attach(MarketSenseItemCatalogDebugWindow)
WindowActions.attach(MarketSenseItemCatalogDebugWindow, DETAIL_HEIGHT, DETAIL_GAP)

-- Kept public for lightweight catalog/UI smoke tests and other debug tools.
MarketSenseItemCatalogDebugWindow.BuildCategoryPath = Presentation.categoryPath
MarketSenseItemCatalogDebugWindow.BuildDisplayTags = Presentation.displayTags
MarketSenseItemCatalogDebugWindow.BuildFilterOptions = Presentation.buildFilterOptions
MarketSenseItemCatalogDebugWindow.MatchesFilter = Presentation.matchesFilter
MarketSenseItemCatalogDebugWindow.BuildOriginOptions = Presentation.buildOriginOptions
MarketSenseItemCatalogDebugWindow.MatchesOriginSelection = Presentation.matchesOriginSelection
MarketSenseItemCatalogDebugWindow.ParseSearchQuery = Presentation.parseSearchQuery
MarketSenseItemCatalogDebugWindow.MatchesSearchQuery = Presentation.matchesSearchQuery
MarketSenseItemCatalogDebugWindow.BuildModHealthStrip = Presentation.buildModHealthStrip
MarketSenseItemCatalogDebugWindow.BuildMathTrail = Presentation.buildMathTrail
MarketSenseItemCatalogDebugWindow.BuildYieldSummary = Presentation.yieldSummary
MarketSenseItemCatalogDebugWindow.BuildBaseItemSummary = Presentation.baseItemSummary
MarketSenseItemCatalogDebugWindow.BuildPriceHeuristicSummary = Presentation.priceHeuristicSummary
MarketSenseItemCatalogDebugWindow.BuildMarketModifierSummary = Presentation.marketModifierSummary
MarketSenseItemCatalogDebugWindow.BuildDetailSubtext = Presentation.buildDetailSubtext
MarketSenseItemCatalogDebugWindow.BuildDetailLines = Presentation.buildDetailLines

function MarketSenseItemCatalogDebugWindow.Open()
    if MarketSenseItemCatalogDebugWindow.instance then
        local window = MarketSenseItemCatalogDebugWindow.instance
        window:setVisible(true)
        window:bringToTop()
        window:refreshCatalog()
        return window
    end

    local window = UI.NewWindow(MarketSenseItemCatalogDebugWindow, {
        title = tr("UI_MarketSenseCatalog_Title",
            "Item Catalog & Evaluator"),
        persistenceKey = "MarketSense.ItemCatalogDebug",
        resizable = true,
        responsiveSpec = {
            width = 1080,
            height = 820,
            minWidth = 700,
            minHeight = 560,
            maxWidth = 1440,
            maxHeight = 980,
        },
    })
    window:initialise()
    window:instantiate()
    window:addToUIManager()
    MarketSenseItemCatalogDebugWindow.instance = window
    return window
end

if PsychopatzCore.DebugHub and PsychopatzCore.DebugHub.RegisterTool then
    PsychopatzCore.DebugHub.RegisterTool({
        id = "marketsense.itemCatalog",
        source = "MarketSense",
        order = 20,
        title = tr("UI_MarketSenseCatalog_ToolTitle", "Item Catalog & Evaluator"),
        description = tr("UI_MarketSenseCatalog_ToolDescription",
            "Display every available MarketSense item by taxonomy and test its runtime evaluator."),
        available = function()
            return MarketSense
                and type(MarketSense.GetAllKnownItems) == "function"
        end,
        action = function() return MarketSenseItemCatalogDebugWindow.Open() end,
    })
end

MarketSense.ItemCatalogDebugWindow = MarketSenseItemCatalogDebugWindow

return MarketSenseItemCatalogDebugWindow
