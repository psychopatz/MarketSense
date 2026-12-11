-- Injects the centered "OPEN ECONOMY STUDIO..." button + active policy badge
-- directly below the single Economy Preset combobox inside the MarketSense
-- sandbox tab across all three PZ sandbox UIs:
--   1. SandboxOptionsScreen      (New SP world setup)
--   2. ServerSettingsScreen      (Host / Dedicated Server setup)
--   3. ISServerSandboxOptionsUI  (Mid-game SP/MP Admin Panel -> Sandbox Options)
-- Keeps the Sandbox Economy Preset combobox synchronized with Economy Studio.

require "MarketSense/MS_Translation"

local PolicyStore = require "MarketSense/Policy/MS_PolicyStore"
local PolicySchema = require "MarketSense/Policy/MS_PolicySchema"

MarketSense = MarketSense or {}
MarketSense.SandboxStudioMount = MarketSense.SandboxStudioMount or {}

local Mount = MarketSense.SandboxStudioMount

local function tr(key, fallback)
    if MarketSense.Translation and type(MarketSense.Translation.GetKey) == "function" then
        return MarketSense.Translation.GetKey(key, fallback)
    end
    return fallback or key or ""
end

local function isMarketSenseCorePage(panel, page)
    if type(panel) == "table" and type(panel.controls) == "table" then
        if panel.controls["MarketSense.EconomyPreset"] ~= nil then
            return true
        end
    end
    if type(page) == "table" and type(page.settings) == "table" then
        for i = 1, #page.settings do
            local s = page.settings[i]
            if type(s) == "table" and s.name == "MarketSense.EconomyPreset" then
                return true
            end
        end
    end
    return false
end

local function activePolicySummary(mode, comboSelected)
    local policy = nil
    if mode == "pregame" then
        policy = PolicyStore.LoadPending()
    elseif MarketSense and type(MarketSense.GetPolicy) == "function" then
        policy = MarketSense.GetPolicy()
    end
    if type(policy) ~= "table" or PolicySchema.IsEmpty(policy) then
        local profile = PolicySchema.GetPresetProfile(comboSelected or 1)
        return string.format("Active Preset: %s  (Prices %d%%, Stock %d%%, Rare %d%%, Wear %d%%)",
            profile.shortName,
            profile.globalPricePercent,
            profile.globalStockPercent,
            profile.rareItemPremiumPercent,
            profile.usedConditionImpactPercent)
    end
    local rows = PolicySchema.DiffSummary(policy)
    local name = tostring((policy.meta and policy.meta.name) or "Custom Economy")
    return "Active Studio Policy: " .. name .. " (" .. tostring(#rows) .. " custom changes)"
end

local function openStudio(mode, combo, statusLabel)
    local Studio = MarketSense.EconomyStudioWindow
        or require "MarketSense/EconomyStudio/MS_EconomyStudioWindow"
    if not Studio or type(Studio.Open) ~= "function" then return nil end
    local presetId = combo and tonumber(combo.selected) or 1
    return Studio.Open({
        mode = mode,
        initialTab = "presets",
        initialPresetId = presetId,
        alwaysOnTop = true,
        onApplied = function(appliedPolicy)
            local targetPreset = (appliedPolicy and appliedPolicy.global and appliedPolicy.global.economyPreset)
                or (PolicySchema.IsEmpty(appliedPolicy) and 1 or 4)
            if combo and combo.selected ~= nil then
                combo.selected = targetPreset
            end
            if statusLabel and type(statusLabel.setName) == "function" then
                statusLabel:setName(activePolicySummary(mode, targetPreset))
            end
        end,
    })
end

function Mount.AttachToPanel(panel, page, mode)
    if type(panel) ~= "table" or panel._msEconomyStudioButton ~= nil then
        return false
    end
    if not isMarketSenseCorePage(panel, page) then
        return false
    end
    if not ISButton or type(ISButton.new) ~= "function" then
        return false
    end

    local combo = panel.controls and panel.controls["MarketSense.EconomyPreset"] or nil
    local labelCtrl = panel.labels and panel.labels["MarketSense.EconomyPreset"] or nil

    -- Align directly underneath the Economy Preset row (aligned with PZ's sandbox column).
    local panelW = (type(panel.getWidth) == "function" and tonumber(panel:getWidth())) or 640
    local leftAnchor = (labelCtrl and type(labelCtrl.getX) == "function" and tonumber(labelCtrl:getX())) or nil
    local rightAnchor = (combo and type(combo.getRight) == "function" and tonumber(combo:getRight())) or nil
    local rowBottom = (combo and type(combo.getBottom) == "function" and tonumber(combo:getBottom()))
        or (type(panel.getScrollHeight) == "function" and tonumber(panel:getScrollHeight()))
        or 64

    local btnW, btnX
    if leftAnchor and rightAnchor and (rightAnchor - leftAnchor) >= 220 then
        btnX = leftAnchor
        btnW = rightAnchor - leftAnchor
    else
        btnW = math.min(360, math.max(260, math.floor(panelW * 0.50)))
        btnX = math.max(16, math.floor((panelW - btnW) / 2))
    end
    local btnH = 32
    local btnY = rowBottom + 20

    local statusLabel = nil
    if ISLabel and type(ISLabel.new) == "function" then
        local summary = activePolicySummary(mode, combo and combo.selected or 1)
        statusLabel = ISLabel:new(btnX, btnY + btnH + 10, 22, summary, 0.78, 0.86, 0.92, 1, UIFont.Small, true)
        statusLabel:initialise()
        statusLabel:instantiate()
        panel:addChild(statusLabel)
        panel._msEconomyStudioStatusLabel = statusLabel
    end

    -- Keep summary label synced when player changes PZ's sandbox Economy Preset dropdown.
    if combo and not combo._msPresetHooked then
        combo._msPresetHooked = true
        local origOnChange = combo.onChange
        combo.onChange = function(target, c, ...)
            if type(origOnChange) == "function" then
                origOnChange(target, c, ...)
            end
            if statusLabel and type(statusLabel.setName) == "function" then
                statusLabel:setName(activePolicySummary(mode, combo.selected))
            end
        end
    end

    local labelText = tr("UI_MarketSenseStudio_OpenButton", "OPEN ECONOMY STUDIO...")
    local button
    button = ISButton:new(btnX, btnY, btnW, btnH, labelText, panel, function()
        -- Hide lingering hover tooltip before raising the Studio modal above SandboxOptionsScreen.
        if button and button.tooltipUI and type(button.tooltipUI.setVisible) == "function" then
            button.tooltipUI:setVisible(false)
            if type(button.tooltipUI.removeFromUIManager) == "function" then
                button.tooltipUI:removeFromUIManager()
            end
        end
        openStudio(mode, combo, statusLabel)
    end)
    button.internal = "MS_ECONOMY_STUDIO"
    button.tooltip = tr("UI_MarketSenseStudio_OpenButtonTooltip",
        "Fine-tune global sliders, categories, subcategories, rarity, mods, per-item overrides, whitelist/blacklist, and shareable presets.")
    button:initialise()
    button:instantiate()
    if type(button.enableAcceptColor) == "function" then
        button:enableAcceptColor()
    end
    panel:addChild(button)
    panel._msEconomyStudioButton = button

    if type(panel.setScrollHeight) == "function" then
        panel:setScrollHeight(btnY + btnH + 46)
    end
    return true
end

local function patchScreenClass(cls, marker, mode)
    if type(cls) ~= "table" or type(cls.createPanel) ~= "function" then
        return false
    end
    if cls[marker] then return true end
    cls[marker] = true
    local originalCreatePanel = cls.createPanel
    cls.createPanel = function(self, arg1, arg2, ...)
        local panel = originalCreatePanel(self, arg1, arg2, ...)
        local page = type(arg2) == "table" and arg2 or arg1
        Mount.AttachToPanel(panel, page, mode)
        return panel
    end
    return true
end

function Mount.Install()
    patchScreenClass(SandboxOptionsScreen, "_msEconomyStudioPatched", "pregame")
    patchScreenClass(ServerSettingsScreen, "_msEconomyStudioPatched", "pregame")
    patchScreenClass(ISServerSandboxOptionsUI, "_msEconomyStudioPatched", "live")
    return true
end

Mount.Install()

if Events and not Mount._hooksInstalled then
    Mount._hooksInstalled = true
    if Events.OnGameBoot and type(Events.OnGameBoot.Add) == "function" then
        Events.OnGameBoot.Add(Mount.Install)
    end
    if Events.OnMainMenuEnter and type(Events.OnMainMenuEnter.Add) == "function" then
        Events.OnMainMenuEnter.Add(Mount.Install)
    end
    if Events.OnGameStart and type(Events.OnGameStart.Add) == "function" then
        Events.OnGameStart.Add(Mount.Install)
    end
end

return Mount
