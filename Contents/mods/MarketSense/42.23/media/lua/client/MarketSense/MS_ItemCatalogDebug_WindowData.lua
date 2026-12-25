-- MarketSense ItemCatalogDebugWindow catalog refresh, filtering, watch, and close lifecycle.
local PC_Util = require "PsychopatzCore/Collections/PC_Util"
local Presentation = require "MarketSense/MS_ItemCatalogDebug_Presentation"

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

local CATALOG_WATCH_TICK_ID = "marketsense.catalog_debug.watch"
local SEARCH_REFRESH_TICK_ID = "marketsense.catalog_debug.search_refresh"

local function compareCatalogRows(left, right)
    local leftPath = left.categoryPath or {}
    local rightPath = right.categoryPath or {}
    for index = 1, math.max(#leftPath, #rightPath) do
        local leftPart = tostring(leftPath[index] or "")
        local rightPart = tostring(rightPath[index] or "")
        if index == 1 then
            local leftOrder = CATEGORY_ORDER[leftPart] or 999
            local rightOrder = CATEGORY_ORDER[rightPart] or 999
            if leftOrder ~= rightOrder then
                return leftOrder < rightOrder
            end
        end
        if lower(leftPart) ~= lower(rightPart) then
            return lower(leftPart) < lower(rightPart)
        end
    end
    local leftName = lower(left.displayName or left.fullType)
    local rightName = lower(right.displayName or right.fullType)
    if leftName == rightName then
        return tostring(left.fullType) < tostring(right.fullType)
    end
    return leftName < rightName
end

local Data = {}

function Data.attach(Window)
    function Window:startCatalogWatch()
        if self.catalogWatchHandler or self.catalogWatchTickBus then
            return
        end

        local handler = function()
            local state = MarketSense and MarketSense.ItemsRegistry
                and MarketSense.ItemsRegistry.state or nil
            if not state or state.rebuildInProgress then return end
            if state.catalog and state.catalog ~= self.catalogReference then
                self:refreshCatalog()
            end
        end

        local tickBus = PsychopatzCore and PsychopatzCore.TickBus or nil
        if tickBus and type(tickBus.Subscribe) == "function" then
            self.catalogWatchTickBus = true
            tickBus.Subscribe(CATALOG_WATCH_TICK_ID, handler, { priority = 220 })
            return
        end

        if not Events or not Events.OnTick or type(Events.OnTick.Add) ~= "function" then
            return
        end
        self.catalogWatchHandler = handler
        Events.OnTick.Add(handler)
    end

    function Window:refreshCatalog()
        self.statusText = nil
        local loaded = true
        if MarketSense and type(MarketSense.EnsureRuntimeRegistryLoaded) == "function" then
            local result = MarketSense.EnsureRuntimeRegistryLoaded(false)
            loaded = result ~= false
        end

        local known = {}
        if loaded and MarketSense
            and type(MarketSense.GetAllKnownItems) == "function"
        then
            local result = MarketSense.GetAllKnownItems()
            if type(result) == "table" then known = result end
        end

        self.allItems = {}
        for fullType, entry in pairs(known) do
            if type(entry) == "table" then
                local row = entry
                row.fullType = tostring(row.fullType or fullType or "")
                if row.fullType ~= "" then
                    row.displayName = safeItemDisplayName(row.fullType)
                    row.categoryPath = categoryPath(row)
                    row._displayTags = displayTags(row)
                    row._searchText = rowSearchText(row)
                    self.allItems[#self.allItems + 1] = row
                end
            end
        end

        -- Keep source in display order so search typing remains O(n).
        PC_Util.sort(self.allItems, compareCatalogRows)
        self:rebuildOriginOptions()
        self:rebuildFilterOptions()
        self:refreshVisibleItems()
        local state = MarketSense and MarketSense.ItemsRegistry
            and MarketSense.ItemsRegistry.state or nil
        self.catalogReference = state and state.catalog or nil
    end

    function Window:rebuildOriginOptions()
        local currentKey = self.originSelection and self.originSelection.key or "all"
        self.originOptions = buildOriginOptions(self.allItems or {})
        local selected = self.originOptions[1]
        for _, option in ipairs(self.originOptions) do
            if option.key == currentKey then
                selected = option
                break
            end
        end
        self.originSelection = selected

        if not self.originCombo then return end
        if self.originCombo.clear then
            self.originCombo:clear()
        else
            self.originCombo.options = {}
            self.originCombo.optionData = {}
        end
        for _, option in ipairs(self.originOptions) do
            self.originCombo:addOptionWithData(option.label, option)
        end
        if self.originCombo.selectData then
            self.originCombo:selectData(selected)
        else
            self.originCombo.selected = 1
        end
    end

    function Window:onOriginChanged()
        local selected = nil
        if self.originCombo and self.originCombo.getOptionData then
            selected = self.originCombo:getOptionData(self.originCombo.selected)
        end
        if type(selected) == "table" then
            self.originSelection = selected
        else
            self.originSelection = self.originOptions[1]
        end
        self:queueVisibleRefresh()
    end

    function Window:rebuildFilterOptions()
        local currentKey = self.filterSelection and self.filterSelection.key or "all"
        self.filterOptions = buildFilterOptions(self.allItems or {})

        local selected = self.filterOptions[1]
        for _, option in ipairs(self.filterOptions) do
            if option.key == currentKey then
                selected = option
                break
            end
        end
        self.filterSelection = selected

        if not self.filterCombo then return end
        if self.filterCombo.clear then
            self.filterCombo:clear()
        else
            self.filterCombo.options = {}
            self.filterCombo.optionData = {}
        end
        for _, option in ipairs(self.filterOptions) do
            self.filterCombo:addOptionWithData(option.label, option)
        end
        if self.filterCombo.selectData then
            self.filterCombo:selectData(selected)
        else
            self.filterCombo.selected = 1
        end
    end

    function Window:onFilterChanged()
        local selected = nil
        if self.filterCombo and self.filterCombo.getOptionData then
            selected = self.filterCombo:getOptionData(self.filterCombo.selected)
        end
        if type(selected) == "table" then
            self.filterSelection = selected
        else
            self.filterSelection = self.filterOptions[1]
        end
        self:queueVisibleRefresh()
    end

    function Window:queueVisibleRefresh()
        self.searchRefreshQueued = true
        self.searchRefreshTicks = 2
        if self.searchRefreshHandler or self.searchRefreshTickBus then return end

        local tickBus = PsychopatzCore and PsychopatzCore.TickBus or nil
        if tickBus and type(tickBus.Subscribe) == "function" then
            self.searchRefreshTickBus = true
            tickBus.Subscribe(SEARCH_REFRESH_TICK_ID, function()
                if not self.searchRefreshQueued then
                    tickBus.Unsubscribe(SEARCH_REFRESH_TICK_ID)
                    self.searchRefreshTickBus = false
                    return
                end
                self.searchRefreshTicks = (self.searchRefreshTicks or 1) - 1
                if self.searchRefreshTicks > 0 then return end
                tickBus.Unsubscribe(SEARCH_REFRESH_TICK_ID)
                self.searchRefreshTickBus = false
                self.searchRefreshQueued = false
                self:refreshVisibleItems()
            end, { priority = 215 })
            return
        end

        if not Events or not Events.OnTick then
            self:refreshVisibleItems()
            return
        end

        local handler
        handler = function()
            if not self.searchRefreshQueued then
                Events.OnTick.Remove(handler)
                self.searchRefreshHandler = nil
                return
            end
            self.searchRefreshTicks = (self.searchRefreshTicks or 1) - 1
            if self.searchRefreshTicks > 0 then return end
            Events.OnTick.Remove(handler)
            self.searchRefreshHandler = nil
            self.searchRefreshQueued = false
            self:refreshVisibleItems()
        end
        self.searchRefreshHandler = handler
        Events.OnTick.Add(handler)
    end

    function Window:refreshVisibleItems()
        if not self.itemList then return end
        self.searchRefreshQueued = false
        local rawQuery = self.search and self.search:getText() or ""
        local parsedQuery = parseSearchQuery(rawQuery)
        self.visibleItems = {}
        for _, row in ipairs(self.allItems or {}) do
            if matchesOriginSelection(row, self.originSelection)
                and matchesFilter(row, self.filterSelection)
                and matchesSearchQuery(row, parsedQuery, row._searchText or rowSearchText(row))
            then
                self.visibleItems[#self.visibleItems + 1] = row
            end
        end
        self.modHealthStrip = buildModHealthStrip(self.visibleItems, self.originSelection, parsedQuery)
        self.itemList:setItems(self.visibleItems)
    end

    function Window:close()
        local tickBus = PsychopatzCore and PsychopatzCore.TickBus or nil
        if tickBus and type(tickBus.Unsubscribe) == "function" then
            if self.searchRefreshTickBus then
                tickBus.Unsubscribe(SEARCH_REFRESH_TICK_ID)
                self.searchRefreshTickBus = false
            end
            if self.catalogWatchTickBus then
                tickBus.Unsubscribe(CATALOG_WATCH_TICK_ID)
                self.catalogWatchTickBus = false
            end
        end
        if self.searchRefreshHandler and Events and Events.OnTick then
            Events.OnTick.Remove(self.searchRefreshHandler)
            self.searchRefreshHandler = nil
        end
        if self.catalogWatchHandler and Events and Events.OnTick then
            Events.OnTick.Remove(self.catalogWatchHandler)
            self.catalogWatchHandler = nil
        end
        self:setVisible(false)
        self:removeFromUIManager()
        Window.instance = nil
    end
end

return Data
