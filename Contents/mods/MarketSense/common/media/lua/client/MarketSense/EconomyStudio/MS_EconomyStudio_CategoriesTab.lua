-- Tab 2: Categories & Subcategories Editor with Interactive Sliders & Live Sample Preview.

require "PsychopatzCore/UI/PsychopatzUI"
require "PsychopatzCore/UI/Components/PsychopatzSlider"

local UI = PsychopatzCore.UI
local Theme = UI.Theme
local Layout = UI.Layout

local CategoriesTab = {}
CategoriesTab.__index = CategoriesTab

local function drawNodeRow(list, y, item, alternate)
    local node = item and item.item or nil
    if not node then return y + list.itemheight end
    UI.DrawListSelection(list, y, list.itemheight, list.selected == item.index, alternate)
    local col = node.isRoot and Theme.colors.text or Theme.colors.textMuted
    local left = Layout.Pixels(8)
    local label = tostring(node.label or node.key) .. " (" .. tostring(node.count or 0) .. ")"
    list:drawText(label, left, y + 6, col.r, col.g, col.b, col.a, UIFont.Small)
    if node.modified then
        UI.DrawBadge(list, "EDITED", list:getWidth() - 10, y + 5, "accent")
    end
    return y + list.itemheight
end

function CategoriesTab.Create(parent, owner)
    local panel = UI.CreatePanel(parent)
    local self = setmetatable({
        panel = panel,
        owner = owner,
        selectedNode = nil,
        samplePreviews = {},
        _syncing = false,
    }, CategoriesTab)

    self.nodeList = UI.CreateList(panel, {
        itemHeight = 28,
        doDrawItem = drawNodeRow,
    })
    self.nodeList.onmousedown = function(_, node)
        self:selectNode(node)
    end

    self.priceSlider = UI.CreateSlider(panel, {
        id = "cat_price_slider", min = 10, max = 500, step = 5, value = 100,
        onChange = function(_, v)
            if self._syncing then return end
            self._syncing = true
            self.pricePctEntry:setText(tostring(math.floor(v + 0.5)))
            self._syncing = false
            self:commitNodeEdits(false)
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
                self:commitNodeEdits(false)
            end
        end,
    })

    self.stockSlider = UI.CreateSlider(panel, {
        id = "cat_stock_slider", min = 10, max = 500, step = 5, value = 100,
        onChange = function(_, v)
            if self._syncing then return end
            self._syncing = true
            self.stockPctEntry:setText(tostring(math.floor(v + 0.5)))
            self._syncing = false
            self:commitNodeEdits(false)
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
                self:commitNodeEdits(false)
            end
        end,
    })

    self.addEntry = UI.CreateTextEntry(panel, {
        width = 90, height = 24, text = "0",
        onTextChange = function()
            if not self._syncing then self:commitNodeEdits(false) end
        end,
    })
    self.minPriceEntry = UI.CreateTextEntry(panel, {
        width = 90, height = 24, numbersOnly = true, text = "",
        onTextChange = function()
            if not self._syncing then self:commitNodeEdits(false) end
        end,
    })

    self.resetNodeBtn = UI.CreateButton(panel, {
        id = "reset_cat", title = "Reset Category to Default", variant = "quiet",
        onclick = function() self:clearNodeEdits() end,
    })

    local tab = self
    function panel:render()
        ISPanel.render(self)
        local text = Theme.colors.text
        local muted = Theme.colors.textMuted
        local pad = 12
        local leftW = math.floor((self:getWidth() - pad * 3) * 0.42)
        local rx = pad * 2 + leftW
        local rw = self:getWidth() - rx - pad
        UI.DrawSectionTitle(self, "Categories & Subcategories", pad, 8, leftW)

        local title = tab.selectedNode and tab.selectedNode.key or "Select a Category or Subcategory"
        UI.DrawSectionTitle(self, title, rx, 8, rw)

        local y = 44
        self:drawText("Price Multiplier:", rx, y + 3, text.r, text.g, text.b, text.a, UIFont.Small)
        self:drawText("%", rx + rw - 12, y + 3, muted.r, muted.g, muted.b, muted.a, UIFont.Small)
        y = y + 38
        self:drawText("Stock Multiplier:", rx, y + 3, text.r, text.g, text.b, text.a, UIFont.Small)
        self:drawText("%", rx + rw - 12, y + 3, muted.r, muted.g, muted.b, muted.a, UIFont.Small)
        y = y + 38
        self:drawText("Flat Price Offset (+/- $):", rx, y + 3, text.r, text.g, text.b, text.a, UIFont.Small)
        y = y + 34
        self:drawText("Minimum Price Floor ($):", rx, y + 3, text.r, text.g, text.b, text.a, UIFont.Small)

        local py = 232
        UI.DrawSectionTitle(self, "Live Sample Preview (Updates As You Drag)", rx, py, rw)
        py = py + 28
        if #tab.samplePreviews == 0 then
            self:drawText("No loaded catalog items in this group yet.", rx, py, muted.r, muted.g, muted.b, muted.a, UIFont.Small)
        else
            for i = 1, #tab.samplePreviews do
                local s = tab.samplePreviews[i]
                local line = string.format("%s:  $%d -> $%d   (stock %d-%d -> %d-%d)",
                    tostring(s.fullType),
                    tonumber(s.currentPrice) or 0,
                    tonumber(s.previewPrice) or 0,
                    tonumber(s.currentStock and s.currentStock.min) or 0,
                    tonumber(s.currentStock and s.currentStock.max) or 0,
                    tonumber(s.previewStock and s.previewStock.min) or 0,
                    tonumber(s.previewStock and s.previewStock.max) or 0)
                self:drawText(Layout.Ellipsize(line, UIFont.Small, rw), rx, py, text.r, text.g, text.b, text.a, UIFont.Small)
                py = py + 24
            end
        end
    end

    return self
end

function CategoriesTab:layout(x, y, w, h)
    Layout.SetBounds(self.panel, x, y, w, h)
    local pad = 12
    local leftW = math.floor((w - pad * 3) * 0.42)
    local rx = pad * 2 + leftW
    local rw = w - rx - pad

    Layout.SetBounds(self.nodeList, pad, 36, leftW, math.max(120, h - 48))

    local labelW = 135
    local boxW = 54
    local sliderW = math.max(90, rw - labelW - boxW - 22)
    Layout.SetBounds(self.priceSlider, rx + labelW, 44, sliderW, 24)
    Layout.SetBounds(self.pricePctEntry, rx + rw - boxW - 16, 44, boxW, 24)

    Layout.SetBounds(self.stockSlider, rx + labelW, 82, sliderW, 24)
    Layout.SetBounds(self.stockPctEntry, rx + rw - boxW - 16, 82, boxW, 24)

    Layout.SetBounds(self.addEntry, rx + rw - 96, 120, 96, 24)
    Layout.SetBounds(self.minPriceEntry, rx + rw - 96, 154, 96, 24)
    Layout.SetBounds(self.resetNodeBtn, rx, 190, 185, 26)
end

function CategoriesTab:selectNode(node)
    self.selectedNode = node
    local model = self.owner.model
    if not model or not node then
        self.samplePreviews = {}
        return
    end
    local rule = node.isRoot
        and model.draft.categories[node.key]
        or model.draft.subcategories[node.key]
    self._syncing = true
    local pPct = rule and rule.pricePercent or 100
    local sPct = rule and rule.stockPercent or 100
    self.priceSlider:setValue(pPct, true)
    self.pricePctEntry:setText(tostring(pPct))
    self.stockSlider:setValue(sPct, true)
    self.stockPctEntry:setText(tostring(sPct))
    self.addEntry:setText(tostring(rule and rule.add or 0))
    self.minPriceEntry:setText(rule and rule.minPrice and tostring(rule.minPrice) or "")
    self._syncing = false
    self.samplePreviews = model:previewSamples(node.samples)
end

function CategoriesTab:commitNodeEdits(rebuildList)
    local model = self.owner.model
    local node = self.selectedNode
    if not model or not node or not model.canEdit then return end
    local rule = {
        pricePercent = tonumber(self.pricePctEntry:getText()),
        stockPercent = tonumber(self.stockPctEntry:getText()),
        add = tonumber(self.addEntry:getText()),
        minPrice = tonumber(self.minPriceEntry:getText()),
    }
    if node.isRoot then
        model:setCategoryRule(node.key, rule)
        node.modified = model.draft.categories[node.key] ~= nil
    else
        model:setSubcategoryRule(node.key, rule)
        node.modified = model.draft.subcategories[node.key] ~= nil
    end
    self.samplePreviews = model:previewSamples(node.samples)
    self.owner:onDraftMutated()
    if rebuildList then self:refresh() end
end

function CategoriesTab:clearNodeEdits()
    local model = self.owner.model
    local node = self.selectedNode
    if not model or not node or not model.canEdit then return end
    if node.isRoot then
        model:setCategoryRule(node.key, nil)
    else
        model:setSubcategoryRule(node.key, nil)
    end
    self.owner:onDraftMutated()
    self:refresh()
end

function CategoriesTab:refresh()
    local model = self.owner.model
    if not model then return end
    local nodes = model:getCategoryNodes()
    local prevKey = self.selectedNode and self.selectedNode.key or nil
    local restored = nil
    self.nodeList:clear()
    for i = 1, #nodes do
        local node = nodes[i]
        self.nodeList:addItem(node.label, node)
        if prevKey and node.key == prevKey then restored = node end
    end
    self:selectNode(restored or nodes[1])
    local editable = model.canEdit == true
    self.priceSlider:setEnabled(editable)
    self.stockSlider:setEnabled(editable)
    self.pricePctEntry:setEditable(editable)
    self.stockPctEntry:setEditable(editable)
    self.addEntry:setEditable(editable)
    self.minPriceEntry:setEditable(editable)
    self.resetNodeBtn:setEnable(editable)
end

return CategoriesTab
