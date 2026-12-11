-- Tab 1: Presets, Interactive Global Sliders & Clipboard Share Code (Economy Studio).
-- Selecting an Economy Preset cascades to all 5 global sliders immediately;
-- dragging any slider updates its numeric box, live previews, and auto-switches
-- the preset dropdown to Custom when values diverge from built-in presets.

require "ISUI/ISComboBox"
require "PsychopatzCore/UI/PsychopatzUI"
require "PsychopatzCore/UI/Components/PsychopatzSlider"

local UI = PsychopatzCore.UI
local Theme = UI.Theme
local Layout = UI.Layout
local PolicyStore = require "MarketSense/Policy/MS_PolicyStore"
local PolicySchema = require "MarketSense/Policy/MS_PolicySchema"

local PresetsTab = {}
PresetsTab.__index = PresetsTab

local PRESET_LABELS = {
    PolicySchema.PRESET_PROFILES[1].name,
    PolicySchema.PRESET_PROFILES[2].name,
    PolicySchema.PRESET_PROFILES[3].name,
    PolicySchema.PRESET_PROFILES[4].name,
}

local SLIDER_SPECS = {
    { key = "globalPricePercent",         label = "Global Item Prices",       min = 10,  max = 500, step = 5, default = 100, suffix = "%" },
    { key = "globalStockPercent",         label = "Global Trader Stock",      min = 10,  max = 500, step = 5, default = 100, suffix = "%" },
    { key = "rareItemPremiumPercent",     label = "Rare & Luxury Premium",    min = 0,   max = 300, step = 5, default = 100, suffix = "%" },
    { key = "usedConditionImpactPercent", label = "Used & Damaged Impact",    min = 0,   max = 200, step = 5, default = 100, suffix = "%" },
    { key = "priceVariationPercent",      label = "Per-Save Price Variation", min = 0,   max = 30,  step = 1, default = 8,   suffix = "%" },
}

local function drawPresetRow(list, y, item, alternate)
    local row = item and item.item or nil
    if not row then return y + list.itemheight end
    UI.DrawListSelection(list, y, list.itemheight, list.selected == item.index, alternate)
    local text = Theme.colors.text
    local muted = Theme.colors.textMuted
    local left = Layout.Pixels(8)
    list:drawText(tostring(row.name or row.slug), left, y + 4, text.r, text.g, text.b, text.a, UIFont.Small)
    local sub = tostring(row.ruleCount or 0) .. " custom rules"
    if row.author and row.author ~= "" then sub = sub .. "  |  by " .. row.author end
    list:drawText(sub, left, y + 20, muted.r, muted.g, muted.b, muted.a, UIFont.Small)
    return y + list.itemheight
end

function PresetsTab.Create(parent, owner)
    local panel = UI.CreatePanel(parent)
    local self = setmetatable({
        panel = panel,
        owner = owner,
        sliders = {},
        valueEntries = {},
        selectedPreset = nil,
        _syncing = false,
    }, PresetsTab)

    self.presetCombo = ISComboBox:new(0, 0, 220, 26, self, function(target)
        local model = target.owner.model
        if not model or not model.canEdit or target._syncing then return end
        model:applyPreset(target.presetCombo.selected)
        target:syncControlsFromModel()
        target.owner:onDraftMutated()
    end)
    self.presetCombo:initialise()
    self.presetCombo:instantiate()
    for i = 1, #PRESET_LABELS do self.presetCombo:addOption(PRESET_LABELS[i]) end
    panel:addChild(self.presetCombo)

    for i = 1, #SLIDER_SPECS do
        local spec = SLIDER_SPECS[i]
        local slider = UI.CreateSlider(panel, {
            id = "slider_" .. spec.key,
            min = spec.min,
            max = spec.max,
            step = spec.step,
            value = spec.default,
            width = 180,
            height = 24,
            onChange = function(_, nextValue)
                if self._syncing then return end
                local model = self.owner.model
                if not model or not model.canEdit then return end
                local rounded = math.floor((tonumber(nextValue) or spec.default) + 0.5)
                model:setGlobal(spec.key, rounded)
                self._syncing = true
                if self.valueEntries[spec.key] then
                    self.valueEntries[spec.key]:setText(tostring(rounded))
                end
                self.presetCombo.selected = model:getEffectiveGlobal("economyPreset", 1)
                self._syncing = false
                self.owner:onDraftMutated()
            end,
        })
        local entry = UI.CreateTextEntry(panel, {
            width = 58, height = 24, numbersOnly = true,
            text = tostring(spec.default),
            onTextChange = function()
                if self._syncing then return end
                local model = self.owner.model
                if not model or not model.canEdit then return end
                local val = tonumber(entry:getText())
                if val == nil then return end
                val = math.max(spec.min, math.min(spec.max, math.floor(val + 0.5)))
                model:setGlobal(spec.key, val)
                self._syncing = true
                slider:setValue(val, true)
                self.presetCombo.selected = model:getEffectiveGlobal("economyPreset", 1)
                self._syncing = false
                self.owner:onDraftMutated()
            end,
        })
        self.sliders[spec.key] = slider
        self.valueEntries[spec.key] = entry
    end

    self.seedEntry = UI.CreateTextEntry(panel, {
        width = 88, height = 24, numbersOnly = true, text = "1",
        onTextChange = function()
            if self._syncing then return end
            local model = self.owner.model
            if not model or not model.canEdit then return end
            local val = tonumber(self.seedEntry:getText())
            if val ~= nil then
                model:setGlobal("priceVariationSeed", val)
                self.owner:onDraftMutated()
            end
        end,
    })
    self.rollSeedBtn = UI.CreateButton(panel, {
        id = "roll_seed", title = "Roll Seed", variant = "quiet",
        onclick = function()
            local model = self.owner.model
            if not model or not model.canEdit then return end
            local cur = tonumber(model:getEffectiveGlobal("priceVariationSeed", 1)) or 1
            local nextSeed = ((cur * 1103515245 + 12345) % 9998) + 1
            model:setGlobal("priceVariationSeed", nextSeed)
            self:syncControlsFromModel()
            self.owner:onDraftMutated()
        end,
    })

    self.presetNameEntry = UI.CreateTextEntry(panel, {
        width = 220, height = 26, text = "My Challenge Economy",
    })
    self.savePresetBtn = UI.CreateButton(panel, {
        id = "save_preset", title = "Save Preset", variant = "primary",
        onclick = function()
            local ok = self.owner.model:savePreset(self.presetNameEntry:getText())
            if ok then self:refresh() end
            self.owner:refreshChrome()
        end,
    })
    self.loadPresetBtn = UI.CreateButton(panel, {
        id = "load_preset", title = "Load Selected", variant = "quiet",
        onclick = function()
            if not self.selectedPreset then return end
            if self.owner.model:loadPreset(self.selectedPreset.slug) then
                self:refresh()
                self.owner:onDraftMutated()
            end
            self.owner:refreshChrome()
        end,
    })
    self.deletePresetBtn = UI.CreateButton(panel, {
        id = "delete_preset", title = "Delete", variant = "quiet",
        onclick = function()
            if not self.selectedPreset then return end
            self.owner.model:deletePreset(self.selectedPreset.slug)
            self.selectedPreset = nil
            self:refresh()
            self.owner:refreshChrome()
        end,
    })

    self.presetList = UI.CreateList(panel, {
        itemHeight = 40,
        doDrawItem = drawPresetRow,
    })
    self.presetList.onmousedown = function(_, item)
        self.selectedPreset = item
    end

    self.copyCodeBtn = UI.CreateButton(panel, {
        id = "copy_code", title = "Copy Share Code", variant = "success",
        onclick = function()
            local ok, code = self.owner.model:copyShareCodeToClipboard()
            if ok and code then self.shareEntry:setText(code) end
            self.owner:refreshChrome()
        end,
    })
    self.pasteCodeBtn = UI.CreateButton(panel, {
        id = "paste_code", title = "Import Clipboard", variant = "primary",
        onclick = function()
            local ok = self.owner.model:pasteShareCodeFromClipboard()
            if ok then
                self:refresh()
                self.owner:onDraftMutated()
            end
            self.owner:refreshChrome()
        end,
    })
    self.shareEntry = UI.CreateTextEntry(panel, {
        width = 300, height = 26, text = "",
    })
    self.importTextBtn = UI.CreateButton(panel, {
        id = "import_text", title = "Import Code", variant = "quiet",
        onclick = function()
            local ok = self.owner.model:importShareCode(self.shareEntry:getText())
            if ok then
                self:refresh()
                self.owner:onDraftMutated()
            end
            self.owner:refreshChrome()
        end,
    })

    local tab = self
    function panel:render()
        ISPanel.render(self)
        local text = Theme.colors.text
        local muted = Theme.colors.textMuted
        local pad = 12
        local leftW = math.floor((self:getWidth() - pad * 3) * 0.50)
        UI.DrawSectionTitle(self, "Global Economy Sliders", pad, 8, leftW)
        self:drawText("Economy Preset", pad, 40, text.r, text.g, text.b, text.a, UIFont.Small)

        local y = 78
        for i = 1, #SLIDER_SPECS do
            local spec = SLIDER_SPECS[i]
            self:drawText(spec.label, pad, y + 3, text.r, text.g, text.b, text.a, UIFont.Small)
            self:drawText(spec.suffix, pad + leftW - 14, y + 3, muted.r, muted.g, muted.b, muted.a, UIFont.Small)
            y = y + 38
        end
        self:drawText("Variation Seed (1-9999)", pad, y + 3, text.r, text.g, text.b, text.a, UIFont.Small)

        local rightX = pad * 2 + leftW
        local rightW = self:getWidth() - rightX - pad
        UI.DrawSectionTitle(self, "Saved Presets", rightX, 8, rightW)
        if tab.presetList and #(tab.presetList.items or {}) == 0 then
            self:drawText("No saved presets yet. Name your setup above and click Save Preset.",
                rightX + 10, 86, muted.r, muted.g, muted.b, muted.a, UIFont.Small)
        end

        local shareY = self:getHeight() - 104
        UI.DrawSectionTitle(self, "Shareable Economy Code (MS1:...) — Copy & Paste to Friends", pad, shareY - 24, self:getWidth() - pad * 2)
        self:drawText("Preset files folder: " .. tostring(PolicyStore.PRESET_FILE_HINT), pad, self:getHeight() - 22,
            muted.r, muted.g, muted.b, muted.a, UIFont.Small)
    end

    return self
end

function PresetsTab:layout(x, y, w, h)
    Layout.SetBounds(self.panel, x, y, w, h)
    local pad = 12
    local leftW = math.floor((w - pad * 3) * 0.50)
    local rightX = pad * 2 + leftW
    local rightW = w - rightX - pad

    Layout.SetBounds(self.presetCombo, pad + 126, 36, math.max(150, leftW - 126), 26)

    local labelColW = 166
    local numBoxW = 54
    local suffixW = 18
    local sliderW = math.max(90, leftW - labelColW - numBoxW - suffixW - 10)
    local fy = 78
    for i = 1, #SLIDER_SPECS do
        local key = SLIDER_SPECS[i].key
        Layout.SetBounds(self.sliders[key], pad + labelColW, fy, sliderW, 24)
        Layout.SetBounds(self.valueEntries[key], pad + leftW - numBoxW - suffixW, fy, numBoxW, 24)
        fy = fy + 38
    end
    Layout.SetBounds(self.seedEntry, pad + labelColW, fy, 92, 24)
    Layout.SetBounds(self.rollSeedBtn, pad + labelColW + 100, fy, 88, 24)

    Layout.SetBounds(self.presetNameEntry, rightX, 36, math.max(120, rightW - 116), 26)
    Layout.SetBounds(self.savePresetBtn, rightX + rightW - 108, 36, 108, 26)

    local listH = math.max(100, h - 224)
    Layout.SetBounds(self.presetList, rightX, 70, rightW, listH)

    local btnY = 70 + listH + 8
    Layout.SetBounds(self.loadPresetBtn, rightX, btnY, 124, 26)
    Layout.SetBounds(self.deletePresetBtn, rightX + 132, btnY, 88, 26)

    local shareY = h - 98
    Layout.SetBounds(self.copyCodeBtn, pad, shareY, 148, 26)
    Layout.SetBounds(self.pasteCodeBtn, pad + 156, shareY, 148, 26)
    Layout.SetBounds(self.shareEntry, pad, shareY + 34, math.max(160, w - pad * 2 - 120), 26)
    Layout.SetBounds(self.importTextBtn, w - pad - 112, shareY + 34, 112, 26)
end

function PresetsTab:syncControlsFromModel()
    local model = self.owner.model
    if not model then return end
    self._syncing = true
    local editable = model.canEdit == true
    self.presetCombo.selected = model:getEffectiveGlobal("economyPreset", 1)
    for i = 1, #SLIDER_SPECS do
        local spec = SLIDER_SPECS[i]
        local val = model:getEffectiveGlobal(spec.key, spec.default)
        self.sliders[spec.key]:setValue(val, true)
        self.sliders[spec.key]:setEnabled(editable)
        self.valueEntries[spec.key]:setText(tostring(val))
        self.valueEntries[spec.key]:setEditable(editable)
    end
    self.seedEntry:setText(tostring(model:getEffectiveGlobal("priceVariationSeed", 1)))
    self.seedEntry:setEditable(editable)
    self.rollSeedBtn:setEnable(editable)
    self._syncing = false
end

function PresetsTab:refresh()
    local model = self.owner.model
    if not model then return end
    self:syncControlsFromModel()
    self.presetNameEntry:setText(tostring((model.draft.meta and model.draft.meta.name) or "Custom Economy"))
    self.presetList:clear()
    for _, preset in ipairs(model:listPresets()) do
        self.presetList:addItem(preset.name or preset.slug, preset)
    end
    self.loadPresetBtn:setEnable(model.canEdit == true)
    self.pasteCodeBtn:setEnable(model.canEdit == true)
    self.importTextBtn:setEnable(model.canEdit == true)
end

return PresetsTab
