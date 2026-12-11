-- Tab 3: Tags, Rarity/Quality Descriptors & Loaded Workshop Mods Editor.

require "PsychopatzCore/UI/PsychopatzUI"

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

    self.pricePctEntry = UI.CreateTextEntry(panel, { width = 100, height = 24, numbersOnly = true, text = "100" })
    self.stockPctEntry = UI.CreateTextEntry(panel, { width = 100, height = 24, numbersOnly = true, text = "100" })
    self.addEntry = UI.CreateTextEntry(panel, { width = 100, height = 24, text = "0" })
    self.minPriceEntry = UI.CreateTextEntry(panel, { width = 100, height = 24, numbersOnly = true, text = "" })
    self.disableModCheck = UI.CreateCheckbox(panel, {
        title = "Disable entire mod in MarketSense / Traders",
        checked = false,
    })

    self.applyBtn = UI.CreateButton(panel, {
        id = "apply_tag_mod", title = "Set Rule", variant = "primary",
        onclick = function() self:commitEdits() end,
    })
    self.clearBtn = UI.CreateButton(panel, {
        id = "clear_tag_mod", title = "Clear Rule", variant = "quiet",
        onclick = function() self:clearEdits() end,
    })

    local tab = self
    function panel:render()
        ISPanel.render(self)
        local text = Theme.colors.text
        local muted = Theme.colors.textMuted
        local pad = 12
        local leftW = math.floor((self:getWidth() - pad * 3) * 0.45)
        local rx = pad * 2 + leftW
        local rw = self:getWidth() - rx - pad

        local title = tab.selectedRow and tab.selectedRow.key or "Select a Tag, Descriptor, or Mod"
        UI.DrawSectionTitle(self, title, rx, 8, rw)

        local y = 44
        self:drawText("Price Multiplier (% — 100 = default):", rx, y + 3, text.r, text.g, text.b, text.a, UIFont.Small); y = y + 34
        if tab.filterKind == "mods" then
            self:drawText("Stock Multiplier (% — 100 = default):", rx, y + 3, text.r, text.g, text.b, text.a, UIFont.Small); y = y + 34
        end
        self:drawText("Flat Price Offset (+/- $):", rx, y + 3, text.r, text.g, text.b, text.a, UIFont.Small); y = y + 34
        self:drawText("Minimum Price Floor ($):", rx, y + 3, text.r, text.g, text.b, text.a, UIFont.Small); y = y + 72

        local py = y + 36
        UI.DrawSectionTitle(self, "Live Sample Price Preview", rx, py, rw)
        py = py + 28
        if #tab.samplePreviews == 0 then
            self:drawText("No loaded catalog items match this selection.", rx, py, muted.r, muted.g, muted.b, muted.a, UIFont.Small)
        else
            for i = 1, #tab.samplePreviews do
                local s = tab.samplePreviews[i]
                local suffix = s.blocked and "  [BLOCKED]" or ""
                local line = string.format("%s:  $%d  ->  $%d%s",
                    tostring(s.fullType), tonumber(s.currentPrice) or 0, tonumber(s.previewPrice) or 0, suffix)
                self:drawText(line, rx, py, text.r, text.g, text.b, text.a, UIFont.Small)
                py = py + 22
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
    self.panel:setX(x); self.panel:setY(y)
    self.panel:setWidth(w); self.panel:setHeight(h)
    local pad = 12
    local leftW = math.floor((w - pad * 3) * 0.45)
    local rx = pad * 2 + leftW
    local rw = w - rx - pad
    local btnW = math.floor((leftW - 12) / 3)

    self.rarityBtn:setX(pad); self.rarityBtn:setY(10); self.rarityBtn:setWidth(btnW); self.rarityBtn:setHeight(26)
    self.tagsBtn:setX(pad + btnW + 6); self.tagsBtn:setY(10); self.tagsBtn:setWidth(btnW); self.tagsBtn:setHeight(26)
    self.modsBtn:setX(pad + (btnW + 6) * 2); self.modsBtn:setY(10); self.modsBtn:setWidth(btnW); self.modsBtn:setHeight(26)

    self.searchEntry:setX(pad); self.searchEntry:setY(42); self.searchEntry:setWidth(leftW); self.searchEntry:setHeight(26)
    self.entryList:setX(pad); self.entryList:setY(74); self.entryList:setWidth(leftW); self.entryList:setHeight(math.max(120, h - 86))

    local isMods = self.filterKind == "mods"
    local ex = rx + math.max(210, rw - 110)
    local fy = 44
    self.pricePctEntry:setX(ex); self.pricePctEntry:setY(fy); self.pricePctEntry:setWidth(100); self.pricePctEntry:setHeight(24); fy = fy + 34
    self.stockPctEntry:setVisible(isMods)
    if isMods then
        self.stockPctEntry:setX(ex); self.stockPctEntry:setY(fy); self.stockPctEntry:setWidth(100); self.stockPctEntry:setHeight(24); fy = fy + 34
    end
    self.addEntry:setX(ex); self.addEntry:setY(fy); self.addEntry:setWidth(100); self.addEntry:setHeight(24); fy = fy + 34
    self.minPriceEntry:setX(ex); self.minPriceEntry:setY(fy); self.minPriceEntry:setWidth(100); self.minPriceEntry:setHeight(24); fy = fy + 34

    self.disableModCheck:setVisible(isMods)
    if isMods then
        self.disableModCheck:setX(rx); self.disableModCheck:setY(fy); self.disableModCheck:setWidth(rw); self.disableModCheck:setHeight(24); fy = fy + 30
    end
    self.applyBtn:setX(rx); self.applyBtn:setY(fy + 4); self.applyBtn:setWidth(116); self.applyBtn:setHeight(26)
    self.clearBtn:setX(rx + 124); self.clearBtn:setY(fy + 4); self.clearBtn:setWidth(116); self.clearBtn:setHeight(26)
end

function TagsModsTab:selectRow(row)
    self.selectedRow = row
    local model = self.owner.model
    if not model or not row then
        self.samplePreviews = {}
        return
    end
    local rule = row.kind == "mod" and model.draft.mods[row.key] or model.draft.tags[row.key]
    self.pricePctEntry:setText(tostring(rule and rule.pricePercent or 100))
    self.stockPctEntry:setText(tostring(rule and rule.stockPercent or 100))
    self.addEntry:setText(tostring(rule and rule.add or 0))
    self.minPriceEntry:setText(rule and rule.minPrice and tostring(rule.minPrice) or "")
    self.disableModCheck:setChecked(rule and rule.disabled == true or false)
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
    else
        model:setTagRule(row.key, rule)
    end
    self.owner:onDraftMutated()
    self:refresh()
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
    self.pricePctEntry:setEditable(editable)
    self.stockPctEntry:setEditable(editable)
    self.addEntry:setEditable(editable)
    self.minPriceEntry:setEditable(editable)
    self.applyBtn:setEnable(editable)
    self.clearBtn:setEnable(editable)
end

return TagsModsTab
