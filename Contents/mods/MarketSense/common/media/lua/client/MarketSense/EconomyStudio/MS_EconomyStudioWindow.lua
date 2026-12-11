-- Unified 5-Tab MarketSense Economy Studio Window (PsychopatzFixedWindow).
-- Non-minimizable, no tiny corner close/pin buttons — matches the Companions
-- Composer UX with a clean title bar and explicit Close / Reset / Apply footer.

require "PsychopatzCore/UI/PsychopatzUI"
require "PsychopatzCore/UI/PsychopatzFixedWindow"
require "PsychopatzCore/UI/PsychopatzDebugHubWindow"
require "MarketSense/MS_PublicAPI"
require "MarketSense/MS_Translation"

local UI = PsychopatzCore.UI
local Theme = UI.Theme
local Layout = UI.Layout
local Model = require "MarketSense/EconomyStudio/MS_EconomyStudio_Model"
local PresetsTab = require "MarketSense/EconomyStudio/MS_EconomyStudio_PresetsTab"
local CategoriesTab = require "MarketSense/EconomyStudio/MS_EconomyStudio_CategoriesTab"
local TagsModsTab = require "MarketSense/EconomyStudio/MS_EconomyStudio_TagsModsTab"
local ItemsRulesTab = require "MarketSense/EconomyStudio/MS_EconomyStudio_ItemsRulesTab"
local DiffTab = require "MarketSense/EconomyStudio/MS_EconomyStudio_DiffTab"
local PolicyClient = require "MarketSense/MS_PolicyClient"

MarketSense = MarketSense or {}

local function tr(key, fallback)
    if MarketSense.Translation and type(MarketSense.Translation.GetKey) == "function" then
        return MarketSense.Translation.GetKey(key, fallback)
    end
    return fallback or key or ""
end

local TAB_SPECS = {
    { id = "presets",    title = "Presets & Global",    module = PresetsTab },
    { id = "categories", title = "Categories",          module = CategoriesTab },
    { id = "tags_mods",  title = "Tags, Rarity & Mods", module = TagsModsTab },
    { id = "items",      title = "Items & Rules",       module = ItemsRulesTab },
    { id = "diff",       title = "Active Changes",      module = DiffTab },
}

local FOOTER_HEIGHT = 48
local TAB_BAR_HEIGHT = 34

MarketSenseEconomyStudioWindow = PsychopatzFixedWindow:derive("MarketSenseEconomyStudioWindow")

function MarketSenseEconomyStudioWindow:initialise()
    PsychopatzFixedWindow.initialise(self)
end

function MarketSenseEconomyStudioWindow:createChildren()
    PsychopatzFixedWindow.createChildren(self)
    -- Match Companions UI: prevent minimize/pin and hide corner X in favor of footer Close.
    if self.closeButton then self.closeButton:setVisible(false) end
    if self.collapseButton then self.collapseButton:setVisible(false) end
    if self.pinButton then self.pinButton:setVisible(false) end

    self.studioOptions = type(self.studioOptions) == "table" and self.studioOptions or {}
    self.model = Model.New({
        mode = self.studioOptions.mode or "live",
        initialPresetId = self.studioOptions.initialPresetId,
    })
    self.activeTabId = self.studioOptions.initialTab or "presets"
    self.tabButtons = {}
    self.tabs = {}

    for i = 1, #TAB_SPECS do
        local spec = TAB_SPECS[i]
        local btn = UI.CreateButton(self, {
            id = "tab_" .. spec.id,
            title = spec.title,
            variant = spec.id == self.activeTabId and "primary" or "quiet",
            onclick = function()
                self:selectTab(spec.id)
            end,
        })
        self.tabButtons[spec.id] = btn
        local tab = spec.module.Create(self, self)
        tab.panel:setVisible(spec.id == self.activeTabId)
        self.tabs[spec.id] = tab
    end

    self.resetDraftBtn = UI.CreateButton(self, {
        id = "studio_reset",
        title = tr("UI_MarketSenseStudio_ResetDraft", "Reset Defaults"),
        variant = "quiet",
        onclick = function()
            if not self.model or not self.model.canEdit then return end
            self.model:resetDraft()
            self:onDraftMutated()
            self:refreshActiveTab()
        end,
    })

    self.closeFooterBtn = UI.CreateButton(self, {
        id = "studio_close",
        title = tr("UI_MarketSenseStudio_Close", "Close"),
        variant = "quiet",
        onclick = function()
            self:close()
        end,
    })

    self.applyBtn = UI.CreateButton(self, {
        id = "studio_apply",
        title = self.model.mode == "pregame"
            and tr("UI_MarketSenseStudio_StageWorld", "Stage for New World")
            or tr("UI_MarketSenseStudio_ApplyWorld", "Apply to World"),
        variant = "success",
        onclick = function()
            local ok = self.model:applyDraft()
            if ok and type(self.studioOptions.onApplied) == "function" then
                pcall(self.studioOptions.onApplied, self.model.draft)
            end
            self:refreshActiveTab()
            self:refreshChrome()
        end,
    })

    PolicyClient.AddListener("economy_studio_window", function(eventName)
        if eventName == "sync" or eventName == "result" then
            if self.model and not self.model:isDirty() then
                self.model:reloadFromActive()
                self:refreshActiveTab()
            end
            self:refreshChrome()
        end
    end)

    self:requestResponsiveLayout(true)
    self:refreshActiveTab()
    self:refreshChrome()
end

function MarketSenseEconomyStudioWindow:selectTab(tabId)
    if not self.tabs[tabId] then return end
    self.activeTabId = tabId
    for i = 1, #TAB_SPECS do
        local id = TAB_SPECS[i].id
        local isCurrent = id == tabId
        UI.SetButtonVariant(self.tabButtons[id], isCurrent and "primary" or "quiet")
        self.tabs[id].panel:setVisible(isCurrent)
    end
    self:requestResponsiveLayout(true)
    self:refreshActiveTab()
    self:refreshChrome()
end

function MarketSenseEconomyStudioWindow:refreshActiveTab()
    local tab = self.tabs and self.tabs[self.activeTabId]
    if tab and type(tab.refresh) == "function" then
        tab:refresh()
    end
end

function MarketSenseEconomyStudioWindow:onDraftMutated()
    -- Update Active Changes badge count live whenever any slider/preset/rule changes.
    local rows = self.model and self.model:getDiffSummary() or {}
    local diffBtn = self.tabButtons and self.tabButtons["diff"]
    if diffBtn and type(diffBtn.setTitle) == "function" then
        local title = #rows > 0 and ("Active Changes (" .. tostring(#rows) .. ")") or "Active Changes"
        diffBtn:setTitle(title)
    end
    self:refreshChrome()
end

function MarketSenseEconomyStudioWindow:refreshChrome()
    if not self.model then return end
    local editable = self.model.canEdit == true
    self.resetDraftBtn:setEnable(editable)
    self.applyBtn:setEnable(editable)
    if self.model.mode == "pregame" then
        self.applyBtn:setTitle(tr("UI_MarketSenseStudio_StageWorld", "Stage for New World"))
    elseif editable then
        self.applyBtn:setTitle(tr("UI_MarketSenseStudio_ApplyWorld", "Apply to World"))
    else
        self.applyBtn:setTitle(tr("UI_MarketSenseStudio_ReadOnly", "Read-Only (Admin)"))
    end
end

function MarketSenseEconomyStudioWindow:onResponsiveLayout()
    -- Respect the window title bar (default top = 30 scaled px, never top = 6!).
    local rect = self:getContentRect({ bottom = 10 })
    local gap = Layout.Pixels(8, self.uiScale)
    local tabH = Layout.Pixels(TAB_BAR_HEIGHT - 6, self.uiScale)
    local tabCount = #TAB_SPECS
    local tabW = math.floor((rect.width - gap * (tabCount - 1)) / tabCount)
    for i = 1, tabCount do
        local spec = TAB_SPECS[i]
        Layout.SetBounds(self.tabButtons[spec.id],
            rect.x + (i - 1) * (tabW + gap), rect.y, tabW, tabH)
    end

    local bodyY = rect.y + tabH + gap
    local footerH = Layout.Pixels(FOOTER_HEIGHT, self.uiScale)
    local bodyH = math.max(220, rect.height - (bodyY - rect.y) - footerH)
    for i = 1, tabCount do
        local tab = self.tabs[TAB_SPECS[i].id]
        if tab and type(tab.layout) == "function" then
            tab:layout(rect.x, bodyY, rect.width, bodyH)
        end
    end

    local btnH = Layout.Pixels(28, self.uiScale)
    local footerY = rect.y + rect.height - btnH
    local applyW = Layout.Pixels(168, self.uiScale)
    local resetW = Layout.Pixels(126, self.uiScale)
    local closeW = Layout.Pixels(92, self.uiScale)

    Layout.SetBounds(self.applyBtn, rect.x + rect.width - applyW, footerY, applyW, btnH)
    Layout.SetBounds(self.resetDraftBtn, rect.x + rect.width - applyW - gap - resetW, footerY, resetW, btnH)
    Layout.SetBounds(self.closeFooterBtn, rect.x + rect.width - applyW - gap - resetW - gap - closeW, footerY, closeW, btnH)
end

function MarketSenseEconomyStudioWindow:render()
    PsychopatzFixedWindow.render(self)
    -- Auto-refresh tabs as soon as a background OnFETick/OnTick catalog rebuild commits.
    local curCatalogRev = MarketSense and type(MarketSense.GetCatalogRevision) == "function"
        and MarketSense.GetCatalogRevision() or 0
    if self._observedCatalogRevision ~= nil and curCatalogRev ~= self._observedCatalogRevision then
        self._observedCatalogRevision = curCatalogRev
        local itemsTab = self.tabs and self.tabs["items"]
        if itemsTab then itemsTab._catalogRevision = nil end
        self:refreshActiveTab()
    elseif self._observedCatalogRevision == nil then
        self._observedCatalogRevision = curCatalogRev
    end

    local rect = self:getContentRect({ bottom = 10 })
    local btnH = Layout.Pixels(28, self.uiScale)
    local footerY = rect.y + rect.height - btnH + 6
    local text = Theme.colors.text
    local muted = Theme.colors.textMuted
    local buildProgress = MarketSense and type(MarketSense.GetCatalogBuildProgress) == "function"
        and MarketSense.GetCatalogBuildProgress() or nil
    local status = ""
    if buildProgress and (buildProgress.active or buildProgress.pending) then
        if buildProgress.active and (buildProgress.total or 0) > 0 then
            status = string.format("Auto-building item catalog (%s): %d%% (%d / %d)...",
                tostring(buildProgress.phase or "items"),
                tonumber(buildProgress.percent) or 0,
                tonumber(buildProgress.processed) or 0,
                tonumber(buildProgress.total) or 0)
        else
            status = "Auto-building item catalog in background..."
        end
    elseif self.model and self.model.statusMessage ~= "" then
        status = self.model.statusMessage
    elseif self.model then
        if not self.model.canEdit then
            status = "Read-only inspection mode (MP Admin required to edit live economy)."
        elseif self.model:isDirty() then
            status = "Unsaved changes — click " .. (self.model.mode == "pregame" and "Stage for New World" or "Apply to World") .. "."
        else
            status = "Policy ready (fingerprint " .. tostring(self.model.baselineFingerprint or "") .. ")."
        end
    end
    local reservedRight = Layout.Pixels(168 + 126 + 92 + 32, self.uiScale)
    local maxW = math.max(120, rect.width - reservedRight)
    local col = ((buildProgress and buildProgress.active) or (self.model and self.model:isDirty())) and text or muted
    self:drawText(Layout.Ellipsize(status, UIFont.Small, maxW), rect.x + 2, footerY,
        col.r, col.g, col.b, col.a, UIFont.Small)
end

function MarketSenseEconomyStudioWindow:close()
    PolicyClient.RemoveListener("economy_studio_window")
    self:setVisible(false)
    self:removeFromUIManager()
    MarketSenseEconomyStudioWindow.instance = nil
end

function MarketSenseEconomyStudioWindow.Open(options)
    options = type(options) == "table" and options or {}
    if MarketSenseEconomyStudioWindow.instance then
        local existing = MarketSenseEconomyStudioWindow.instance
        if existing.studioOptions and existing.studioOptions.mode ~= (options.mode or "live") then
            existing:close()
        else
            existing:setVisible(true)
            existing:bringToTop()
            existing.studioOptions = options
            existing.model:reloadFromActive()
            if options.initialTab then existing:selectTab(options.initialTab) end
            existing:refreshActiveTab()
            existing:onDraftMutated()
            return existing
        end
    end

    local window = UI.NewWindow(MarketSenseEconomyStudioWindow, {
        title = tr("UI_MarketSenseStudio_Title", "MarketSense Economy Studio"),
        persistenceKey = "MarketSense.EconomyStudio",
        resizable = true,
        collapsible = false,
        pin = true,
        responsiveSpec = {
            width = 1040,
            height = 760,
            minWidth = 780,
            minHeight = 560,
            maxWidth = 1440,
            maxHeight = 960,
        },
    })
    window.studioOptions = options
    window:initialise()
    window:instantiate()
    window:addToUIManager()
    if options.alwaysOnTop == true and type(window.setAlwaysOnTop) == "function" then
        window:setAlwaysOnTop(true)
    end
    window:onDraftMutated()
    MarketSenseEconomyStudioWindow.instance = window
    return window
end

if PsychopatzCore.DebugHub and PsychopatzCore.DebugHub.RegisterTool then
    PsychopatzCore.DebugHub.RegisterTool({
        id = "marketsense.economyStudio",
        source = "MarketSense",
        order = 15,
        title = tr("UI_MarketSenseStudio_ToolTitle", "Economy Studio & Presets"),
        description = tr("UI_MarketSenseStudio_ToolDescription",
            "Fine-tune prices, categories, rarity, mods, overrides, whitelist/blacklist, and share presets."),
        available = function()
            return MarketSense and type(MarketSense.GetPolicy) == "function"
        end,
        action = function()
            return MarketSenseEconomyStudioWindow.Open({ mode = "live" })
        end,
    })
end

local cmdReg = PsychopatzCore.UI and PsychopatzCore.UI.CommandHubRegistry or nil
if cmdReg and type(cmdReg.RegisterCategory) == "function" then
    cmdReg.RegisterCategory({
        id = "marketsense_economy",
        source = "MarketSense",
        order = 85,
        childID = "marketsense_economy",
        useChildren = false,
        titleKey = "UI_MarketSenseStudio_HubTitle",
        titleFallback = "Economy",
        tooltipKey = "UI_MarketSenseStudio_HubTooltip",
        tooltipFallback = "Open MarketSense Economy Studio (configure prices, overrides & presets)",
        enabled = function()
            return MarketSense and type(MarketSense.GetPolicy) == "function"
        end,
        onClick = function()
            MarketSenseEconomyStudioWindow.Open({ mode = "live" })
        end,
    })
end

MarketSense.EconomyStudioWindow = MarketSenseEconomyStudioWindow
return MarketSenseEconomyStudioWindow
