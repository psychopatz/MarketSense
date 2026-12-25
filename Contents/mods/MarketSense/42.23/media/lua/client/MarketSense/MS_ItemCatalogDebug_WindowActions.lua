-- MarketSense ItemCatalogDebugWindow button actions, inspection, and detail rendering.
require "PsychopatzCore/UI/PsychopatzUI"
local Presentation = require "MarketSense/MS_ItemCatalogDebug_Presentation"

local UI = PsychopatzCore.UI
local Theme = UI.Theme
local Layout = UI.Layout
local tr = Presentation.tr
local trFormat = Presentation.trFormat
local timestampMs = Presentation.timestampMs
local buildDetailLines = Presentation.buildDetailLines

local Actions = {}

function Actions.attach(Window, detailHeight, detailGap)
    function Window:onCollapseAll()
        self.itemList:collapseAll()
    end

    function Window:onExpandAll()
        self.itemList:expandAll()
    end

    function Window:onRefreshCatalog()
        self.runtimeGenerationStatus = nil
        self:refreshCatalog()
    end

    function Window:onGenerateRuntimeItems()
        if self.runtimeGenerationBusy then return end
        self.runtimeGenerationBusy = true
        self.runtimeGenerationStatus = tr("UI_MarketSenseCatalog_RuntimeGenerating",
            "Generating MarketSense runtime catalog...")

        local startedAt = timestampMs()
        local ok, result
        if MarketSense and type(MarketSense.RegenerateItemRegistry) == "function" then
            result = MarketSense.RegenerateItemRegistry()
            ok = true
        elseif MarketSense
            and type(MarketSense.EnsureRuntimeRegistryLoaded) == "function"
        then
            result = MarketSense.EnsureRuntimeRegistryLoaded(true)
            ok = true
        else
            ok, result = false, "MarketSense runtime catalog generation is unavailable."
        end
        local finishedAt = timestampMs()
        self.runtimeGenerationBusy = false

        if not ok then
            self.runtimeGenerationStatus = trFormat(
                "UI_MarketSenseCatalog_RuntimeGenerationFailed",
                "MarketSense runtime catalog generation failed: %s", tostring(result))
            return
        end

        if MarketSense and type(MarketSense.ClearRuntimeCache) == "function" then
            MarketSense.ClearRuntimeCache()
        end
        self.selectedItem = nil
        self.selectedDetails = nil
        self:refreshCatalog()

        local itemCount = result and tonumber(result.total)
            or #(self.allItems or {})
        local groupCount = result and (tonumber(result.groupCount)
            or (type(result.files) == "table" and #result.files)) or 0
        if startedAt and finishedAt then
            local elapsed = math.max(0, math.floor(finishedAt - startedAt))
            self.runtimeGenerationStatus = trFormat(
                "UI_MarketSenseCatalog_RuntimeGeneration",
                "Generated %s MarketSense items (%s groups) in %s ms. Output: ModStorage (local/marketsense)",
                tostring(itemCount), tostring(groupCount), tostring(elapsed))
        else
            self.runtimeGenerationStatus = trFormat(
                "UI_MarketSenseCatalog_RuntimeGenerationNoTiming",
                "Generated %s MarketSense items (%s groups). Output: ModStorage (local/marketsense)",
                tostring(itemCount), tostring(groupCount))
        end
    end

    function Window:onExportParitySnapshot()
        if not MarketSense or type(MarketSense.ExportLiveParitySnapshot) ~= "function" then
            self.runtimeGenerationStatus = "Parity snapshot export is unavailable."
            return
        end
        local ok, pathOrErr, snapshot = MarketSense.ExportLiveParitySnapshot()
        if not ok then
            self.runtimeGenerationStatus = "Parity export failed: " .. tostring(pathOrErr)
            return
        end
        local staleNote = (snapshot and snapshot.catalogStale)
            and " [WARNING: catalog is still stale - click Generate MarketSense catalog first!]"
            or ""
        self.runtimeGenerationStatus = string.format(
            "Exported live parity snapshot (%d items, policy=%s) -> %s%s",
            tonumber(snapshot and snapshot.itemCount) or 0,
            tostring(snapshot and snapshot.policyFingerprint or "-"),
            tostring(pathOrErr),
            staleNote
        )
    end

    function Window:inspectItem(row)
        self.runtimeGenerationStatus = nil
        self.selectedItem = row
        self.selectedDetails = nil
        if not row or not MarketSense then return end
        if type(MarketSense.DebugItem) == "function" then
            self.selectedDetails = MarketSense.DebugItem(row.fullType, true)
        elseif type(MarketSense.GetPriceDetails) == "function" then
            self.selectedDetails = MarketSense.GetPriceDetails(row.fullType, true)
        end
    end

    function Window:onItemSelected(row)
        self:inspectItem(row)
    end

    function Window:onItemActivated(row)
        self:inspectItem(row)
    end

    function Window:render()
        PsychopatzWindow.render(self)
        local rect = self:getContentRect({
            top = 110,
            bottom = detailHeight + detailGap,
        })
        local count = #(self.visibleItems or {})
        local progress = MarketSense and type(MarketSense.GetCatalogBuildProgress) == "function"
            and MarketSense.GetCatalogBuildProgress() or nil
        local suffix
        if progress and (progress.active or progress.pending) then
            if progress.active and (progress.total or 0) > 0 then
                suffix = string.format("Rebuilding (%s %d%%)  |  %d / %d",
                    tostring(progress.phase or "items"),
                    tonumber(progress.percent) or 0,
                    count, #(self.allItems or {}))
            else
                suffix = string.format("Rebuild pending...  |  %d / %d",
                    count, #(self.allItems or {}))
            end
        else
            suffix = string.format("%d / %d", count, #(self.allItems or {}))
        end
        local headingText = self.modHealthStrip
            and Layout.Ellipsize(self.modHealthStrip, UIFont.Small, math.max(120, rect.width - 140))
            or tr("UI_MarketSenseCatalog_Heading", "AVAILABLE MARKET ITEMS")
        UI.DrawSectionTitle(self,
            headingText,
            rect.x, rect.y - Layout.Pixels(22, self.uiScale), rect.width, suffix)

        local scaledDetailHeight = Layout.Pixels(detailHeight, self.uiScale)
        local detailY = self:getHeight() - scaledDetailHeight
        UI.DrawSurface(self, rect.x, detailY, rect.width, scaledDetailHeight, true)
        local detailText
        local detailLines
        if self.runtimeGenerationStatus then
            detailText = self.runtimeGenerationStatus
        elseif self.selectedItem then
            local details = self.selectedDetails or {}
            local status = details.marketEligible == false
                and tr("UI_MarketSenseCatalog_NotEligible", "NOT ELIGIBLE")
                or tr("UI_MarketSenseCatalog_Ready", "READY")
            local catalogPrice = math.floor(tonumber(self.selectedItem.price) or 0)
            detailText = trFormat("UI_MarketSenseCatalog_SelectedHeader",
                "%s  |  Catalog price: $%d  |  %s",
                self.selectedItem.displayName or self.selectedItem.fullType,
                catalogPrice, status)
            detailLines = buildDetailLines(self.selectedItem, details)
        elseif self.statusText then
            detailText = self.statusText
        else
            detailText = tr("UI_MarketSenseCatalog_SelectItem",
                "Select an item to run the MarketSense debug evaluator.")
        end
        local text = Theme.colors.text
        local titleFont = UIFont.Medium or UIFont.Small
        local textWidth = math.max(40, rect.width - Layout.Pixels(20, self.uiScale))
        self:drawText(Layout.Ellipsize(detailText, UIFont.Small,
            textWidth), rect.x + Layout.Pixels(10, self.uiScale),
            detailY + Layout.Pixels(9, self.uiScale),
            text.r, text.g, text.b, text.a, titleFont)
        if detailLines then
            local x = rect.x + Layout.Pixels(10, self.uiScale)
            local y = detailY + Layout.Pixels(37, self.uiScale)
            local lineHeight = Layout.Pixels(18, self.uiScale)
            local labelGap = Layout.Pixels(8, self.uiScale)
            local labelColor = Theme.colors.textMuted
            for index, line in ipairs(detailLines) do
                local label = tostring(line.label or "") .. ":"
                local labelWidth = Theme.TextWidth(UIFont.Small, label) + labelGap
                local valueWidth = math.max(40, textWidth - labelWidth)
                self:drawText(label, x, y, labelColor.r, labelColor.g,
                    labelColor.b, labelColor.a, UIFont.Small)
                self:drawText(Layout.Ellipsize(tostring(line.value or ""),
                    UIFont.Small, valueWidth), x + labelWidth, y,
                    text.r, text.g, text.b, text.a, UIFont.Small)
                y = y + lineHeight
                if index >= 8 then break end
            end
        end
    end
end

return Actions
