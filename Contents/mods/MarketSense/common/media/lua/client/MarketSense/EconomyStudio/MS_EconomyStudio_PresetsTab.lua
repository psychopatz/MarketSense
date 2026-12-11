-- Tab 1: Presets, Global Sliders & Clipboard Share Code (Economy Studio).

require "ISUI/ISComboBox"
require "PsychopatzCore/UI/PsychopatzUI"

local UI = PsychopatzCore.UI
local Theme = UI.Theme
local Layout = UI.Layout
local PolicyStore = require "MarketSense/Policy/MS_PolicyStore"

local PresetsTab = {}
PresetsTab.__index = PresetsTab

local PRESET_LABELS = {
    "Standard (Default)",
    "Abundant (Cheaper & More Stock)",
    "Harsh (Expensive & Scarce)",
    "Custom (Sliders Only)",
}

local GLOBAL_FIELDS = {
    { key = "globalPricePercent", label = "Global Price (%)", default = 100, hint = "10-500" },
    { key = "globalStockPercent", label = "Global Stock (%)", default = 100, hint = "10-500" },
    { key = "rareItemPremiumPercent", label = "Rare & Luxury Premium (%)", default = 100, hint = "0-300" },
    { key = "usedConditionImpactPercent", label = "Used/Damaged Impact (%)", default = 100, hint = "0-200" },
    { key = "priceVariationPercent", label = "Per-Save Variation (%)", default = 8, hint = "0-30" },
    { key = "priceVariationSeed", label = "Variation Seed", default = 1, hint = "1-9999" },
}

local function drawPresetRow(list, y, item, alternate)
    local row = item and item.item or nil
    if not row then return y + list.itemheight end
    UI.DrawListSelection(list, y, list.itemheight, list.selected == item.index, alternate)
    local text = Theme.colors.text
    local muted = Theme.colors.textMuted
    local left = Layout.Pixels(8)
    list:drawText(tostring(row.name or row.slug), left, y + 4, text.r, text.g, text.b, text.a, UIFont.Small)
    local sub = tostring(row.ruleCount or 0) .. " rules"
    if row.author and row.author ~= "" then sub = sub .. " | by " .. row.author end
    list:drawText(sub, left, y + 20, muted.r, muted.g, muted.b, muted.a, UIFont.Small)
    return y + list.itemheight
end

function PresetsTab.Create(parent, owner)
    local panel = UI.CreatePanel(parent)
    local self = setmetatable({
        panel = panel,
        owner = owner,
        fieldEntries = {},
        selectedPreset = nil,
    }, PresetsTab)

    self.presetCombo = ISComboBox:new(0, 0, 220, 26, self, function(target)
        local model = target.owner.model
        if not model or not model.canEdit then return end
        model:setGlobal("economyPreset", target.presetCombo.selected)
        target.owner:onDraftMutated()
    end)
    self.presetCombo:initialise()
    self.presetCombo:instantiate()
    for i = 1, #PRESET_LABELS do self.presetCombo:addOption(PRESET_LABELS[i]) end
    panel:addChild(self.presetCombo)

    for i = 1, #GLOBAL_FIELDS do
        local spec = GLOBAL_FIELDS[i]
        local entry = UI.CreateTextEntry(panel, {
            width = 110, height = 24, numbersOnly = true,
            text = tostring(spec.default),
            onTextChange = function()
                local model = self.owner.model
                if not model or not model.canEdit or self._syncing then return end
                local val = tonumber(entry:getText())
                if val ~= nil then
                    model:setGlobal(spec.key, val)
                    self.owner:onDraftMutated()
                end
            end,
        })
        self.fieldEntries[spec.key] = entry
    end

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
                self.owner:onDraftMutated()
                self:refresh()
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
    self.presetList.onmousedown = function(listSelf, item)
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
                self.owner:onDraftMutated()
                self:refresh()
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
                self.owner:onDraftMutated()
                self:refresh()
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
        local leftW = math.floor((self:getWidth() - pad * 3) * 0.48)
        UI.DrawSectionTitle(self, "Global Economy Policy", pad, 8, leftW)
        self:drawText("Economy Preset", pad, 38, text.r, text.g, text.b, text.a, UIFont.Small)
        local y = 74
        for i = 1, #GLOBAL_FIELDS do
            local spec = GLOBAL_FIELDS[i]
            self:drawText(spec.label, pad, y + 3, text.r, text.g, text.b, text.a, UIFont.Small)
            self:drawText("(" .. spec.hint .. ")", pad + leftW - 60, y + 3, muted.r, muted.g, muted.b, muted.a, UIFont.Small)
            y = y + 34
        end
        local rightX = pad * 2 + leftW
        local rightW = self:getWidth() - rightX - pad
        UI.DrawSectionTitle(self, "Saved Presets & Sharing", rightX, 8, rightW)
        self:drawText("Folder: " .. tostring(PolicyStore.PRESET_FILE_HINT), rightX, self:getHeight() - 24,
            muted.r, muted.g, muted.b, muted.a, UIFont.Small)
        local shareY = self:getHeight() - 104
        UI.DrawSectionTitle(self, "Share Code (MS1:...) — Discord / Friends", pad, shareY - 24, self:getWidth() - pad * 2)
    end

    return self
end

function PresetsTab:layout(x, y, w, h)
    self.panel:setX(x); self.panel:setY(y)
    self.panel:setWidth(w); self.panel:setHeight(h)
    local pad = 12
    local leftW = math.floor((w - pad * 3) * 0.48)
    local rightX = pad * 2 + leftW
    local rightW = w - rightX - pad

    self.presetCombo:setX(pad + 130); self.presetCombo:setY(34)
    self.presetCombo:setWidth(math.max(140, leftW - 134))

    local fy = 74
    for i = 1, #GLOBAL_FIELDS do
        local entry = self.fieldEntries[GLOBAL_FIELDS[i].key]
        entry:setX(pad + leftW - 165)
        entry:setY(fy)
        entry:setWidth(95)
        entry:setHeight(24)
        fy = fy + 34
    end

    self.presetNameEntry:setX(rightX); self.presetNameEntry:setY(34)
    self.presetNameEntry:setWidth(math.max(120, rightW - 116)); self.presetNameEntry:setHeight(26)
    self.savePresetBtn:setX(rightX + rightW - 108); self.savePresetBtn:setY(34)
    self.savePresetBtn:setWidth(108); self.savePresetBtn:setHeight(26)

    local listH = math.max(110, h - 220)
    self.presetList:setX(rightX); self.presetList:setY(68)
    self.presetList:setWidth(rightW); self.presetList:setHeight(listH)

    local btnY = 68 + listH + 6
    self.loadPresetBtn:setX(rightX); self.loadPresetBtn:setY(btnY)
    self.loadPresetBtn:setWidth(120); self.loadPresetBtn:setHeight(26)
    self.deletePresetBtn:setX(rightX + 128); self.deletePresetBtn:setY(btnY)
    self.deletePresetBtn:setWidth(88); self.deletePresetBtn:setHeight(26)

    local shareY = h - 98
    self.copyCodeBtn:setX(pad); self.copyCodeBtn:setY(shareY)
    self.copyCodeBtn:setWidth(145); self.copyCodeBtn:setHeight(26)
    self.pasteCodeBtn:setX(pad + 153); self.pasteCodeBtn:setY(shareY)
    self.pasteCodeBtn:setWidth(145); self.pasteCodeBtn:setHeight(26)
    self.shareEntry:setX(pad); self.shareEntry:setY(shareY + 34)
    self.shareEntry:setWidth(math.max(160, w - pad * 2 - 120)); self.shareEntry:setHeight(26)
    self.importTextBtn:setX(w - pad - 112); self.importTextBtn:setY(shareY + 34)
    self.importTextBtn:setWidth(112); self.importTextBtn:setHeight(26)
end

function PresetsTab:refresh()
    local model = self.owner.model
    if not model then return end
    self._syncing = true
    self.presetCombo.selected = model:getEffectiveGlobal("economyPreset", 1)
    for i = 1, #GLOBAL_FIELDS do
        local spec = GLOBAL_FIELDS[i]
        local entry = self.fieldEntries[spec.key]
        entry:setText(tostring(model:getEffectiveGlobal(spec.key, spec.default)))
        entry:setEditable(model.canEdit == true)
    end
    self.presetNameEntry:setText(tostring((model.draft.meta and model.draft.meta.name) or "Custom Economy"))
    self.presetList:clear()
    for _, preset in ipairs(model:listPresets()) do
        self.presetList:addItem(preset.name or preset.slug, preset)
    end
    self.loadPresetBtn:setEnable(model.canEdit == true)
    self.pasteCodeBtn:setEnable(model.canEdit == true)
    self.importTextBtn:setEnable(model.canEdit == true)
    self._syncing = false
end

return PresetsTab
