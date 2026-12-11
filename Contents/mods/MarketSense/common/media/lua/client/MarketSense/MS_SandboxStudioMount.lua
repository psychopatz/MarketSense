-- Injects the "OPEN ECONOMY STUDIO..." button + active policy badge directly
-- inside the MarketSense sandbox options tab across all three PZ sandbox UIs:
--   1. SandboxOptionsScreen      (New SP world setup)
--   2. ServerSettingsScreen      (Host / Dedicated Server setup)
--   3. ISServerSandboxOptionsUI  (Mid-game SP/MP Admin Panel -> Sandbox Options)
-- Zero vanilla file overrides; guarded against duplicate injection.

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
        if panel.controls["MarketSense.EconomyPreset"] ~= nil
            or panel.controls["MarketSense.GlobalPricePercent"] ~= nil
        then
            return true
        end
    end
    if type(page) == "table" and type(page.settings) == "table" then
        for i = 1, #page.settings do
            local s = page.settings[i]
            if type(s) == "table"
                and (s.name == "MarketSense.EconomyPreset" or s.name == "MarketSense.GlobalPricePercent")
            then
                return true
            end
        end
    end
    return false
end

local function activePolicySummary(mode)
    local policy = nil
    if mode == "pregame" then
        policy = PolicyStore.LoadPending()
    elseif MarketSense and type(MarketSense.GetPolicy) == "function" then
        policy = MarketSense.GetPolicy()
    end
    if type(policy) ~= "table" or PolicySchema.IsEmpty(policy) then
        return tr("UI_MarketSenseStudio_SandboxSummaryDefault",
            "Active Policy: Default (using Sandbox sliders above)")
    end
    local _, counts = PolicySchema.DiffSummary(policy)
    local total = (counts.global or 0) + (counts.categories or 0) + (counts.subcategories or 0)
        + (counts.tags or 0) + (counts.mods or 0) + (counts.items or 0)
        + (counts.blacklist or 0) + (counts.whitelist or 0)
    local name = tostring((policy.meta and policy.meta.name) or "Custom Policy")
    return "Active Policy: " .. name .. " (" .. tostring(total) .. " custom rules)"
end

local function openStudio(mode, statusLabel)
    local Studio = MarketSense.EconomyStudioWindow
        or require "MarketSense/EconomyStudio/MS_EconomyStudioWindow"
    if not Studio or type(Studio.Open) ~= "function" then return nil end
    return Studio.Open({
        mode = mode,
        initialTab = "presets",
        alwaysOnTop = true,
        onApplied = function()
            if statusLabel and type(statusLabel.setName) == "function" then
                statusLabel:setName(activePolicySummary(mode))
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

    local baseY = (type(panel.getScrollHeight) == "function" and tonumber(panel:getScrollHeight()))
        or (type(panel.getHeight) == "function" and tonumber(panel:getHeight()))
        or 260
    local panelW = (type(panel.getWidth) == "function" and tonumber(panel:getWidth())) or 640
    local btnW = math.min(340, math.max(240, math.floor(panelW * 0.45)))
    local btnH = 30
    local btnX = math.max(16, math.floor((panelW - btnW) / 2))
    local btnY = baseY + 18

    local statusLabel = nil
    if ISLabel and type(ISLabel.new) == "function" then
        local summary = activePolicySummary(mode)
        statusLabel = ISLabel:new(btnX, btnY + btnH + 8, 20, summary, 0.78, 0.86, 0.92, 1, UIFont.Small, true)
        statusLabel:initialise()
        statusLabel:instantiate()
        panel:addChild(statusLabel)
        panel._msEconomyStudioStatusLabel = statusLabel
    end

    local labelText = tr("UI_MarketSenseStudio_OpenButton", "OPEN ECONOMY STUDIO...")
    local button = ISButton:new(btnX, btnY, btnW, btnH, labelText, panel, function()
        openStudio(mode, statusLabel)
    end)
    button.internal = "MS_ECONOMY_STUDIO"
    button.tooltip = tr("UI_MarketSenseStudio_OpenButtonTooltip",
        "Fine-tune categories, subcategories, rarity, mods, per-item overrides, whitelist/blacklist, and import/export shareable presets.")
    button:initialise()
    button:instantiate()
    if type(button.enableAcceptColor) == "function" then
        button:enableAcceptColor()
    end
    panel:addChild(button)
    panel._msEconomyStudioButton = button

    if type(panel.setScrollHeight) == "function" then
        panel:setScrollHeight(btnY + btnH + 40)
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
        -- SandboxOptionsScreen / ISServerSandboxOptionsUI pass (page);
        -- ServerSettingsScreen passes (category, page).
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
