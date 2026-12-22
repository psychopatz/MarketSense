-- Tab 3: Tags, Rarity/Quality Descriptors & Loaded Workshop Mods with Interactive Sliders.

require "PsychopatzCore/UI/PsychopatzUI"
require "PsychopatzCore/UI/Components/PsychopatzSlider"

local UI = PsychopatzCore.UI
local Theme = UI.Theme
local Layout = UI.Layout

local TagsModsTab = {}
TagsModsTab.__index = TagsModsTab

local function drawEntryRow(list, y, item, alternate)
    local row = item and item.item or nil
    if not row then return y + list.itemheight end
    UI.DrawListSelection(list, y, list.itemheight, list.selected == item.index, alternate)
    local col = Theme.colors.text
    local left = Layout.Pixels(8)
    local text = tostring(row.label or row.key) .. " (" .. tostring(row.count or 0) .. ")"
    list:drawText(text, left, y + 6, col.r, col.g, col.b, col.a, UIFont.Small)
    if row.modified then
        UI.DrawBadge(list, "EDITED", list:getWidth() - 10, y + 5, "accent")
    end
    return y + list.itemheight
end

function TagsModsTab.Create(parent, owner)
    local panel = UI.CreatePanel(parent)
    local self = setmetatable({
        panel = panel,
        owner = owner,
        filterKind = "rarity_quality",
        selectedRow = nil,
        samplePreviews = {},
        _syncing = false,
    }, TagsModsTab)

    self.rarityBtn = UI.CreateButton(panel, {
        id = "filter_rq", title = "Rarity & Quality", variant = "primary",
        onclick = function() self:setFilterKind("rarity_quality") end,
    })
    self.tagsBtn = UI.CreateButton(panel, {
        id = "filter_tags", title = "Themes & Tags", variant = "quiet",
        onclick = function() self:setFilterKind("themes_tags") end,
    })
    self.modsBtn = UI.CreateButton(panel, {
        id = "filter_mods", title = "Loaded Mods", variant = "quiet",
        onclick = function() self:setFilterKind("mods") end,
    })
    self.searchEntry = UI.CreateSearchEntry(panel, {
        width = 200, height = 26, clearButton = true,
        onTextChange = function() self:refreshListOnly() end,
    })

    self.entryList = UI.CreateList(panel, {
        itemHeight = 28,
        doDrawItem = drawEntryRow,
    })
    self.entryList.onmousedown = function(_, row)
        self:selectRow(row)
    end

    self.priceSlider = UI.CreateSlider(panel, {
        id = "tag_price_slider", min = 10, max = 500, step = 5, value = 100,
        onChange = function(_, v)
            if self._syncing then return end
            self._syncing = true
            self.pricePctEntry:setText(tostring(math.floor(v + 0.5)))
            self._syncing = false
            self:commitEdits()
        end,
    })
    self.pricePctEntry = UI.CreateTextEntry(panel, {
        width = 58, height = 24, numbersOnly = true, text = "100",
        onTextChange = function()
            if self._syncing then return end
            local v = tonumber(self.pricePctEntry:getText())
            if v then
                self._syncing = true
                self.priceSlider:setValue(v, true)
                self._syncing = false
                self:commitEdits()
            end
        end,
    })

    self.stockSlider = UI.CreateSlider(panel, {
        id = "mod_stock_slider", min = 10, max = 500, step = 5, value = 100,
        onChange = function(_, v)
            if self._syncing then return end
            self._syncing = true
            self.stockPctEntry:setText(tostring(math.floor(v + 0.5)))
            self._syncing = false
            self:commitEdits()
        end,
    })
    self.stockPctEntry = UI.CreateTextEntry(panel, {
        width = 58, height = 24, numbersOnly = true, text = "100",
        onTextChange = function()
            if self._syncing then return end
            local v = tonumber(self.stockPctEntry:getText())
            if v then
                self._syncing = true
                self.stockSlider:setValue(v, true)
                self._syncing = false
                self:commitEdits()
            end
        end,
    })

    self.addEntry = UI.CreateTextEntry(panel, {
        width = 96, height = 24, text = "0",
        onTextChange = function()
            if not self._syncing then self:commitEdits() end
        end,
    })
    self.minPriceEntry = UI.CreateTextEntry(panel, {
        width = 96, height = 24, numbersOnly = true, text = "",
        onTextChange = function()
            if not self._syncing then self:commitEdits() end
        end,
    })
    self.disableModCheck = UI.CreateCheckbox(panel, {
        title = "Disable entire mod in MarketSense / Traders",
        checked = false,
        onChange = function()
            if not self._syncing then self:commitEdits() end
        end,
    })

    self.clearBtn = UI.CreateButton(panel, {
        id = "clear_tag_mod", title = "Reset Rule to Default", variant = "quiet",
        onclick = function() self:clearEdits() end,
    })

    local tab = self
    function panel:render()
        ISPanel.render(self)
        local text = Theme.colors.text
        local muted = Theme.colors.textMuted
        local pad = 12
        local leftW = math.floor((self:getWidth() - pad * 3) * 0.44)
        local rx = pad * 2 + leftW
        local rw = self:getWidth() - rx - pad

        local title = tab.selectedRow and tab.selectedRow.key or "Select a Tag, Descriptor, or Mod"
        UI.DrawSectionTitle(self, title, rx, 8, rw)

        local y = 44
        self:drawText("Price Multiplier:", rx, y + 3, text.r, text.g, text.b, text.a, UIFont.Small)
        self:drawText("%", rx + rw - 12, y + 3, muted.r, muted.g, muted.b, muted.a, UIFont.Small)
        y = y + 38
        if tab.filterKind == "mods" then
            self:drawText("Stock Multiplier:", rx, y + 3, text.r, text.g, text.b, text.a, UIFont.Small)
            self:drawText("%", rx + rw - 12, y + 3, muted.r, muted.g, muted.b, muted.a, UIFont.Small)
            y = y + 38
        end
        self:drawText("Flat Price Offset (+/- $):", rx, y + 3, text.r, text.g, text.b, text.a, UIFont.Small); y = y + 34
        self:drawText("Minimum Price Floor ($):", rx, y + 3, text.r, text.g, text.b, text.a, UIFont.Small)

        local py = tab.filterKind == "mods" and 272 or 212
        UI.DrawSectionTitle(self, "Live Sample Preview (Updates As You Drag)", rx, py, rw)
        py = py + 28
        if #tab.samplePreviews == 0 then
            self:drawText("No loaded catalog items match this selection.", rx, py, muted.r, muted.g, muted.b, muted.a, UIFont.Small)
        else
            for i = 1, #tab.samplePreviews do
                local s = tab.samplePreviews[i]
                local suffix = s.blocked and "  [BLOCKED]" or ""
                local line = string.format("%s:  $%d -> $%d%s",
                    tostring(s.fullType), tonumber(s.currentPrice) or 0, tonumber(s.previewPrice) or 0, suffix)
                self:drawText(Layout.Ellipsize(line, UIFont.Small, rw), rx, py, text.r, text.g, text.b, text.a, UIFont.Small)
                py = py + 24
            end
        end
    end

    return self
end

function TagsModsTab:setFilterKind(kind)
    self.filterKind = kind
    UI.SetButtonVariant(self.rarityBtn, kind == "rarity_quality" and "primary" or "quiet")
    UI.SetButtonVariant(self.tagsBtn, kind == "themes_tags" and "primary" or "quiet")
    UI.SetButtonVariant(self.modsBtn, kind == "mods" and "primary" or "quiet")
    self:layout(self.panel:getX(), self.panel:getY(), self.panel:getWidth(), self.panel:getHeight())
    self:refresh()
end

function TagsModsTab:layout(x, y, w, h)
    Layout.SetBounds(self.panel, x, y, w, h)
    local pad = 12
    local leftW = math.floor((w - pad * 3) * 0.44)
    local rx = pad * 2 + leftW
    local rw = w - rx - pad
    local btnW = math.floor((leftW - 12) / 3)

    Layout.SetBounds(self.rarityBtn, pad, 10, btnW, 26)
    Layout.SetBounds(self.tagsBtn, pad + btnW + 6, 10, btnW, 26)
    Layout.SetBounds(self.modsBtn, pad + (btnW + 6) * 2, 10, btnW, 26)

    Layout.SetBounds(self.searchEntry, pad, 42, leftW, 26)
    Layout.SetBounds(self.entryList, pad, 74, leftW, math.max(120, h - 86))

    local isMods = self.filterKind == "mods"
    local labelW = 135
    local boxW = 54
    local sliderW = math.max(90, rw - labelW - boxW - 22)
    local fy = 44
    Layout.SetBounds(self.priceSlider, rx + labelW, fy, sliderW, 24)
    Layout.SetBounds(self.pricePctEntry, rx + rw - boxW - 16, fy, boxW, 24)
    fy = fy + 38

    self.stockSlider:setVisible(isMods)
    self.stockPctEntry:setVisible(isMods)
    if isMods then
        Layout.SetBounds(self.stockSlider, rx + labelW, fy, sliderW, 24)
        Layout.SetBounds(self.stockPctEntry, rx + rw - boxW - 16, fy, boxW, 24)
        fy = fy + 38
    end
    Layout.SetBounds(self.addEntry, rx + rw - 96, fy, 96, 24); fy = fy + 34
    Layout.SetBounds(self.minPriceEntry, rx + rw - 96, fy, 96, 24); fy = fy + 34

    self.disableModCheck:setVisible(isMods)
    if isMods then
        Layout.SetBounds(self.disableModCheck, rx, fy, rw, 24); fy = fy + 30
    end
    Layout.SetBounds(self.clearBtn, rx, fy + 4, 175, 26)
end

function TagsModsTab:selectRow(row)
    self.selectedRow = row
    local model = self.owner.model
    if not model or not row then
        self.samplePreviews = {}
        return
    end
    local rule = row.kind == "mod" and model.draft.mods[row.key] or model.draft.tags[row.key]
    self._syncing = true
    local pPct = rule and rule.pricePercent or 100
    local sPct = rule and rule.stockPercent or 100
    self.priceSlider:setValue(pPct, true)
    self.pricePctEntry:setText(tostring(pPct))
    self.stockSlider:setValue(sPct, true)
    self.stockPctEntry:setText(tostring(sPct))
    self.addEntry:setText(tostring(rule and rule.add or 0))
    self.minPriceEntry:setText(rule and rule.minPrice and tostring(rule.minPrice) or "")
    self.disableModCheck:setChecked(rule and rule.disabled == true or false)
    self._syncing = false
    self.samplePreviews = model:previewSamples(row.samples)
end

function TagsModsTab:commitEdits()
    local model = self.owner.model
    local row = self.selectedRow
    if not model or not row or not model.canEdit then return end
    local rule = {
        pricePercent = tonumber(self.pricePctEntry:getText()),
        add = tonumber(self.addEntry:getText()),
        minPrice = tonumber(self.minPriceEntry:getText()),
    }
    if row.kind == "mod" then
        rule.stockPercent = tonumber(self.stockPctEntry:getText())
        rule.disabled = self.disableModCheck:getChecked() == true
        model:setModRule(row.key, rule)
        row.modified = model.draft.mods[row.key] ~= nil
    else
        model:setTagRule(row.key, rule)
        row.modified = model.draft.tags[row.key] ~= nil
    end
    self.samplePreviews = model:previewSamples(row.samples)
    self.owner:onDraftMutated()
end

function TagsModsTab:clearEdits()
    local model = self.owner.model
    local row = self.selectedRow
    if not model or not row or not model.canEdit then return end
    if row.kind == "mod" then
        model:setModRule(row.key, nil)
    else
        model:setTagRule(row.key, nil)
    end
    self.owner:onDraftMutated()
    self:refresh()
end

function TagsModsTab:refreshListOnly()
    local model = self.owner.model
    if not model then return end
    local rows = model:getTagAndModEntries(self.filterKind, self.searchEntry:getText())
    local prevKey = self.selectedRow and self.selectedRow.key or nil
    local restored = nil
    self.entryList:clear()
    for i = 1, #rows do
        local row = rows[i]
        self.entryList:addItem(row.label, row)
        if prevKey and row.key == prevKey then restored = row end
    end
    self:selectRow(restored or rows[1])
end

function TagsModsTab:refresh()
    self:refreshListOnly()
    local editable = self.owner.model and self.owner.model.canEdit == true or false
    self.priceSlider:setEnabled(editable)
    self.stockSlider:setEnabled(editable)
    self.pricePctEntry:setEditable(editable)
    self.stockPctEntry:setEditable(editable)
    self.addEntry:setEditable(editable)
    self.minPriceEntry:setEditable(editable)
    self.clearBtn:setEnable(editable)
end

return TagsModsTab
