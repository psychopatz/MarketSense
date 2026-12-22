-- Tab 5: Human-Readable Active Changes (Sparse Diff Audit) with Dormant Badges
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
    local left = Layout.Pixels(10)
    local maxW = math.max(120, list:getWidth() - (row.dormant and 130 or 24))
    local title = tostring(row.displayTitle or row.key or "")
    local detail = tostring(row.summary or "")
    list:drawText(Layout.Ellipsize(title, UIFont.Small, maxW), left, y + 5,
        text.r, text.g, text.b, text.a, UIFont.Small)
    list:drawText(Layout.Ellipsize(detail, UIFont.Small, maxW), left, y + 22,
        muted.r, muted.g, muted.b, muted.a, UIFont.Small)
    if row.dormant then
        UI.DrawBadge(list, "MOD NOT LOADED", list:getWidth() - 10, y + 10, "warning")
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
        totalCount = 0,
    }, DiffTab)

    self.diffList = UI.CreateList(panel, {
        itemHeight = 44,
        doDrawItem = drawDiffRow,
    })
    self.diffList.onmousedown = function(_, row)
        self.selectedRow = row
    end

    self.revertBtn = UI.CreateButton(panel, {
        id = "revert_diff_row", title = "Revert Selected Change", variant = "quiet",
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
        local muted = Theme.colors.textMuted
        local c = tab.counts or {}
        local total = tab.totalCount or 0
        local header
        if total == 0 then
            header = "Active Changes: None (using Standard default economy)"
        else
            local parts = {}
            if (c.global or 0) > 0 then parts[#parts + 1] = tostring(c.global) .. " Global" end
            if (c.categories or 0) > 0 then parts[#parts + 1] = tostring(c.categories) .. " Categories" end
            if (c.subcategories or 0) > 0 then parts[#parts + 1] = tostring(c.subcategories) .. " Subcategories" end
            if (c.tags or 0) > 0 then parts[#parts + 1] = tostring(c.tags) .. " Tags" end
            if (c.mods or 0) > 0 then parts[#parts + 1] = tostring(c.mods) .. " Mods" end
            if (c.items or 0) > 0 then parts[#parts + 1] = tostring(c.items) .. " Items" end
            local ruleTotal = (c.blacklist or 0) + (c.whitelist or 0)
            if ruleTotal > 0 then parts[#parts + 1] = tostring(ruleTotal) .. " Blacklist/Whitelist" end
            if (c.dormant or 0) > 0 then parts[#parts + 1] = tostring(c.dormant) .. " Dormant" end
            header = "Active Changes (" .. tostring(total) .. "):  " .. table.concat(parts, "  |  ")
        end
        UI.DrawSectionTitle(self, header, pad, 8, self:getWidth() - pad * 2)
        if total == 0 then
            self:drawText(
                "No custom changes yet. Adjust sliders, pick a preset, or override items/categories in the other tabs.",
                pad + 10, 56, muted.r, muted.g, muted.b, muted.a, UIFont.Small
            )
        end
    end

    return self
end

function DiffTab:layout(x, y, w, h)
    Layout.SetBounds(self.panel, x, y, w, h)
    local pad = 12
    Layout.SetBounds(self.diffList, pad, 36, w - pad * 2, math.max(120, h - 82))
    Layout.SetBounds(self.revertBtn, pad, h - 38, 196, 26)
end

function DiffTab:refresh()
    local model = self.owner.model
    if not model then return end
    local rows, counts = model:getDiffSummary()
    self.counts = counts or {}
    self.totalCount = #rows
    self.diffList:clear()
    for i = 1, #rows do
        self.diffList:addItem(rows[i].displayTitle or rows[i].key or "", rows[i])
    end
    self.revertBtn:setEnable(model.canEdit == true and #rows > 0)
end

return DiffTab
