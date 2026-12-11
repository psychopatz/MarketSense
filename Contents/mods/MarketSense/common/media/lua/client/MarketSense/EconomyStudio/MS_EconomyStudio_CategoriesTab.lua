-- Tab 2: Categories & Subcategories Editor with Live Sample Price Preview.

require "PsychopatzCore/UI/PsychopatzUI"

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
    }, CategoriesTab)

    self.nodeList = UI.CreateList(panel, {
        itemHeight = 28,
        doDrawItem = drawNodeRow,
    })
    self.nodeList.onmousedown = function(_, node)
        self:selectNode(node)
    end

    self.pricePctEntry = UI.CreateTextEntry(panel, { width = 100, height = 24, numbersOnly = true, text = "100" })
    self.stockPctEntry = UI.CreateTextEntry(panel, { width = 100, height = 24, numbersOnly = true, text = "100" })
    self.addEntry = UI.CreateTextEntry(panel, { width = 100, height = 24, text = "0" })
    self.minPriceEntry = UI.CreateTextEntry(panel, { width = 100, height = 24, numbersOnly = true, text = "" })

    self.applyNodeBtn = UI.CreateButton(panel, {
        id = "apply_cat", title = "Set Rule", variant = "primary",
        onclick = function() self:commitNodeEdits() end,
    })
    self.resetNodeBtn = UI.CreateButton(panel, {
        id = "reset_cat", title = "Clear Rule", variant = "quiet",
        onclick = function() self:clearNodeEdits() end,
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
        UI.DrawSectionTitle(self, "Categories & Subcategories", pad, 8, leftW)

        local title = tab.selectedNode and tab.selectedNode.key or "Select a Category or Subcategory"
        UI.DrawSectionTitle(self, title, rx, 8, rw)

        local y = 44
        self:drawText("Price Multiplier (% — 100 = default):", rx, y + 3, text.r, text.g, text.b, text.a, UIFont.Small); y = y + 34
        self:drawText("Stock Multiplier (% — 100 = default):", rx, y + 3, text.r, text.g, text.b, text.a, UIFont.Small); y = y + 34
        self:drawText("Flat Price Offset (+/- $):", rx, y + 3, text.r, text.g, text.b, text.a, UIFont.Small); y = y + 34
        self:drawText("Minimum Price Floor ($ — blank = none):", rx, y + 3, text.r, text.g, text.b, text.a, UIFont.Small); y = y + 44

        local py = y + 44
        UI.DrawSectionTitle(self, "Live Sample Price Preview", rx, py, rw)
        py = py + 28
        if #tab.samplePreviews == 0 then
            self:drawText("No catalog items loaded in this group yet.", rx, py, muted.r, muted.g, muted.b, muted.a, UIFont.Small)
        else
            for i = 1, #tab.samplePreviews do
                local s = tab.samplePreviews[i]
                local line = string.format("%s:  $%d  ->  $%d   (stock %d-%d -> %d-%d)",
                    tostring(s.fullType),
                    tonumber(s.currentPrice) or 0,
                    tonumber(s.previewPrice) or 0,
                    tonumber(s.currentStock and s.currentStock.min) or 0,
                    tonumber(s.currentStock and s.currentStock.max) or 0,
                    tonumber(s.previewStock and s.previewStock.min) or 0,
                    tonumber(s.previewStock and s.previewStock.max) or 0)
                self:drawText(line, rx, py, text.r, text.g, text.b, text.a, UIFont.Small)
                py = py + 22
            end
        end
    end

    return self
end

function CategoriesTab:layout(x, y, w, h)
    self.panel:setX(x); self.panel:setY(y)
    self.panel:setWidth(w); self.panel:setHeight(h)
    local pad = 12
    local leftW = math.floor((w - pad * 3) * 0.44)
    local rx = pad * 2 + leftW
    local rw = w - rx - pad

    self.nodeList:setX(pad); self.nodeList:setY(36)
    self.nodeList:setWidth(leftW); self.nodeList:setHeight(math.max(120, h - 48))

    local ex = rx + math.max(220, rw - 110)
    self.pricePctEntry:setX(ex); self.pricePctEntry:setY(44); self.pricePctEntry:setWidth(100); self.pricePctEntry:setHeight(24)
    self.stockPctEntry:setX(ex); self.stockPctEntry:setY(78); self.stockPctEntry:setWidth(100); self.stockPctEntry:setHeight(24)
    self.addEntry:setX(ex); self.addEntry:setY(112); self.addEntry:setWidth(100); self.addEntry:setHeight(24)
    self.minPriceEntry:setX(ex); self.minPriceEntry:setY(146); self.minPriceEntry:setWidth(100); self.minPriceEntry:setHeight(24)

    self.applyNodeBtn:setX(rx); self.applyNodeBtn:setY(184); self.applyNodeBtn:setWidth(116); self.applyNodeBtn:setHeight(26)
    self.resetNodeBtn:setX(rx + 124); self.resetNodeBtn:setY(184); self.resetNodeBtn:setWidth(116); self.resetNodeBtn:setHeight(26)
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
    self.pricePctEntry:setText(tostring(rule and rule.pricePercent or 100))
    self.stockPctEntry:setText(tostring(rule and rule.stockPercent or 100))
    self.addEntry:setText(tostring(rule and rule.add or 0))
    self.minPriceEntry:setText(rule and rule.minPrice and tostring(rule.minPrice) or "")
    self.samplePreviews = model:previewSamples(node.samples)
end

function CategoriesTab:commitNodeEdits()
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
    else
        model:setSubcategoryRule(node.key, rule)
    end
    self.owner:onDraftMutated()
    self:refresh()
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
    self.pricePctEntry:setEditable(editable)
    self.stockPctEntry:setEditable(editable)
    self.addEntry:setEditable(editable)
    self.minPriceEntry:setEditable(editable)
    self.applyNodeBtn:setEnable(editable)
    self.resetNodeBtn:setEnable(editable)
end

return CategoriesTab
