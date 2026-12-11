-- Tab 5: Active Changes (Sparse Diff Audit) with Dormant/Unloaded-Mod Badges
-- and 1-Click Per-Rule Revert.

require "PsychopatzCore/UI/PsychopatzUI"

local UI = PsychopatzCore.UI
local Theme = UI.Theme
local Layout = UI.Layout

local DiffTab = {}
DiffTab.__index = DiffTab

local function drawDiffRow(list, y, item, alternate)
    local row = item and item.item or nil
    if not row then return y + list.itemheight end
    UI.DrawListSelection(list, y, list.itemheight, list.selected == item.index, alternate)
    local text = Theme.colors.text
    local muted = Theme.colors.textMuted
    local left = Layout.Pixels(8)
    local title = "[" .. string.upper(tostring(row.section or "")) .. "]  " .. tostring(row.key or "")
    list:drawText(title, left, y + 4, text.r, text.g, text.b, text.a, UIFont.Small)
    list:drawText(tostring(row.summary or ""), left, y + 20, muted.r, muted.g, muted.b, muted.a, UIFont.Small)
    if row.dormant then
        UI.DrawBadge(list, "NOT LOADED", list:getWidth() - 10, y + 8, "warning")
    end
    return y + list.itemheight
end

function DiffTab.Create(parent, owner)
    local panel = UI.CreatePanel(parent)
    local self = setmetatable({
        panel = panel,
        owner = owner,
        selectedRow = nil,
        counts = {},
    }, DiffTab)

    self.diffList = UI.CreateList(panel, {
        itemHeight = 40,
        doDrawItem = drawDiffRow,
    })
    self.diffList.onmousedown = function(_, row)
        self.selectedRow = row
    end

    self.revertBtn = UI.CreateButton(panel, {
        id = "revert_diff_row", title = "Revert Selected Rule", variant = "quiet",
        onclick = function()
            if not self.selectedRow or not self.owner.model.canEdit then return end
            self.owner.model:revertDiffRow(self.selectedRow)
            self.selectedRow = nil
            self.owner:onDraftMutated()
            self:refresh()
        end,
    })

    local tab = self
    function panel:render()
        ISPanel.render(self)
        local pad = 12
        local c = tab.counts or {}
        local total = (c.global or 0) + (c.categories or 0) + (c.subcategories or 0)
            + (c.tags or 0) + (c.mods or 0) + (c.items or 0)
            + (c.blacklist or 0) + (c.whitelist or 0)
        local summary = string.format(
            "Active Overrides: %d total  (Global:%d  Cat:%d  Sub:%d  Tags:%d  Mods:%d  Items:%d  Rules:%d  Dormant:%d)",
            total, c.global or 0, c.categories or 0, c.subcategories or 0,
            c.tags or 0, c.mods or 0, c.items or 0, (c.blacklist or 0) + (c.whitelist or 0), c.dormant or 0
        )
        UI.DrawSectionTitle(self, summary, pad, 8, self:getWidth() - pad * 2)
    end

    return self
end

function DiffTab:layout(x, y, w, h)
    self.panel:setX(x); self.panel:setY(y)
    self.panel:setWidth(w); self.panel:setHeight(h)
    local pad = 12
    self.diffList:setX(pad); self.diffList:setY(36)
    self.diffList:setWidth(w - pad * 2); self.diffList:setHeight(math.max(120, h - 82))
    self.revertBtn:setX(pad); self.revertBtn:setY(h - 38)
    self.revertBtn:setWidth(180); self.revertBtn:setHeight(26)
end

function DiffTab:refresh()
    local model = self.owner.model
    if not model then return end
    local rows, counts = model:getDiffSummary()
    self.counts = counts or {}
    self.diffList:clear()
    for i = 1, #rows do
        self.diffList:addItem(rows[i].key or "", rows[i])
    end
    self.revertBtn:setEnable(model.canEdit == true)
end

return DiffTab
