-- Unified 5-Tab MarketSense Economy Studio Window (PsychopatzWindow).
-- Works in Pre-Game (SandboxOptionsScreen / ServerSettingsScreen) and
-- Live World (Admin Panel / Command Hub / Debug Hub; Read-Only for non-admins).

require "PsychopatzCore/UI/PsychopatzUI"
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
    { id = "presets",    title = "Presets & Global",  module = PresetsTab },
    { id = "categories", title = "Categories",        module = CategoriesTab },
    { id = "tags_mods",  title = "Tags, Rarity & Mods", module = TagsModsTab },
    { id = "items",      title = "Items & Rules",     module = ItemsRulesTab },
    { id = "diff",       title = "Active Changes",    module = DiffTab },
}

local FOOTER_HEIGHT = 46
local TAB_BAR_HEIGHT = 34

MarketSenseEconomyStudioWindow = PsychopatzWindow:derive("MarketSenseEconomyStudioWindow")

function MarketSenseEconomyStudioWindow:initialise()
    PsychopatzWindow.initialise(self)
end

function MarketSenseEconomyStudioWindow:createChildren()
    PsychopatzWindow.createChildren(self)

    self.studioOptions = type(self.studioOptions) == "table" and self.studioOptions or {}
    self.model = Model.New({
        mode = self.studioOptions.mode or "live",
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
    local rect = self:getContentRect({ top = 6, bottom = 6 })
    local pad = 8
    local tabCount = #TAB_SPECS
    local tabW = math.floor((rect.width - pad * (tabCount - 1)) / tabCount)
    for i = 1, tabCount do
        local spec = TAB_SPECS[i]
        local btn = self.tabButtons[spec.id]
        btn:setX(rect.x + (i - 1) * (tabW + pad))
        btn:setY(rect.y)
        btn:setWidth(tabW)
        btn:setHeight(TAB_BAR_HEIGHT - 6)
    end

    local bodyY = rect.y + TAB_BAR_HEIGHT
    local bodyH = math.max(220, rect.height - TAB_BAR_HEIGHT - FOOTER_HEIGHT)
    for i = 1, tabCount do
        local tab = self.tabs[TAB_SPECS[i].id]
        if tab and type(tab.layout) == "function" then
            tab:layout(rect.x, bodyY, rect.width, bodyH)
        end
    end

    local footerY = rect.y + rect.height - FOOTER_HEIGHT + 10
    self.applyBtn:setX(rect.x + rect.width - 170)
    self.applyBtn:setY(footerY)
    self.applyBtn:setWidth(170)
    self.applyBtn:setHeight(28)

    self.resetDraftBtn:setX(rect.x + rect.width - 310)
    self.resetDraftBtn:setY(footerY)
    self.resetDraftBtn:setWidth(132)
    self.resetDraftBtn:setHeight(28)
end

function MarketSenseEconomyStudioWindow:render()
    PsychopatzWindow.render(self)
    local rect = self:getContentRect({ top = 6, bottom = 6 })
    local footerY = rect.y + rect.height - FOOTER_HEIGHT + 14
    local text = Theme.colors.text
    local muted = Theme.colors.textMuted
    local status = (self.model and self.model.statusMessage ~= "") and self.model.statusMessage or ""
    if status == "" and self.model then
        if not self.model.canEdit then
            status = "Read-only inspection mode (MP Admin required to edit live economy)."
        elseif self.model:isDirty() then
            status = "Unsaved draft changes — click Apply to activate."
        else
            status = "Policy active (fingerprint " .. tostring(self.model.baselineFingerprint or "") .. ")."
        end
    end
    local maxW = math.max(120, rect.width - 330)
    local col = (self.model and self.model:isDirty()) and text or muted
    self:drawText(Layout.Ellipsize(status, UIFont.Small, maxW), rect.x + 4, footerY,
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
            existing.model:reloadFromActive()
            if options.initialTab then existing:selectTab(options.initialTab) end
            existing:refreshActiveTab()
            existing:refreshChrome()
            return existing
        end
    end

    local window = UI.NewWindow(MarketSenseEconomyStudioWindow, {
        title = tr("UI_MarketSenseStudio_Title", "MarketSense Economy Studio"),
        persistenceKey = "MarketSense.EconomyStudio",
        resizable = true,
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
    MarketSenseEconomyStudioWindow.instance = window
    return window
end

-- Register in DebugHub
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

-- Register in CommandHub (so SP players & MP Admins can open Economy Studio mid-game in 1 click)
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
