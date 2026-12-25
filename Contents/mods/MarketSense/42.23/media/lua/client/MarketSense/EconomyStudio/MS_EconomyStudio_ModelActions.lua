-- Preset I/O, MS1 clipboard share-code codec, and apply actions for EconomyStudioModel.
local PolicySchema = require "MarketSense/Policy/MS_PolicySchema"
local PolicyStore = require "MarketSense/Policy/MS_PolicyStore"
local PolicyClient = require "MarketSense/MS_PolicyClient"

local Actions = {}

function Actions.attach(Model)
    function Model:listPresets()
        return PolicyStore.ListPresets()
    end

    function Model:savePreset(name)
        local ok, slugOrErr, saved = PolicyStore.SavePreset(name, self.draft)
        if ok then
            self.draft = saved
            self.statusMessage = "Saved preset: " .. tostring(saved.meta and saved.meta.name or slugOrErr)
        else
            self.statusMessage = "Save failed: " .. tostring(slugOrErr)
        end
        return ok, slugOrErr
    end

    function Model:loadPreset(slugOrName)
        if not self.canEdit then return false, "read_only" end
        local loaded, err = PolicyStore.LoadPreset(slugOrName)
        if not loaded then
            self.statusMessage = "Load failed: " .. tostring(err)
            return false, err
        end
        self.draft = loaded
        self.statusMessage = "Loaded preset: " .. tostring(loaded.meta and loaded.meta.name or slugOrName)
        return true, loaded
    end

    function Model:deletePreset(slugOrName)
        local ok, err = PolicyStore.DeletePreset(slugOrName)
        self.statusMessage = ok and ("Deleted preset: " .. tostring(slugOrName)) or ("Delete failed: " .. tostring(err))
        return ok, err
    end

    function Model:exportShareCode()
        return PolicySchema.EncodeShareCode(self.draft)
    end

    function Model:copyShareCodeToClipboard()
        local code, err = self:exportShareCode()
        if not code then
            self.statusMessage = "Export failed: " .. tostring(err)
            return false, err
        end
        if Clipboard and type(Clipboard.setClipboard) == "function" then
            Clipboard.setClipboard(code)
            self.statusMessage = "Copied MS1 share code (" .. tostring(#code) .. " chars) to clipboard."
            return true, code
        end
        self.statusMessage = "Share code ready (" .. tostring(#code) .. " chars)."
        return true, code
    end

    function Model:importShareCode(rawCode)
        if not self.canEdit then return false, "read_only" end
        local decoded, err, warnings = PolicySchema.DecodeShareCode(rawCode)
        if not decoded then
            self.statusMessage = "Import rejected: " .. tostring(err)
            return false, err
        end
        self.draft = decoded
        self.lastWarnings = warnings or {}
        local _, counts = self:getDiffSummary()
        self.statusMessage = "Imported '" .. tostring(decoded.meta and decoded.meta.name or "Preset")
            .. "' (dormant=" .. tostring(counts.dormant or 0) .. "). Click Apply to activate."
        return true, decoded, warnings
    end

    function Model:pasteShareCodeFromClipboard()
        if not Clipboard or type(Clipboard.getClipboard) ~= "function" then
            self.statusMessage = "Clipboard API unavailable; paste into the box instead."
            return false, "clipboard_unavailable"
        end
        local text = Clipboard.getClipboard()
        return self:importShareCode(text)
    end

    function Model:applyDraft()
        if not self.canEdit then
            self.statusMessage = "Admin permissions required to edit live MP economy."
            return false, "admin_required"
        end
        local ok, err = PolicyClient.SubmitApply(self.draft, {
            preGame = self.mode == "pregame",
        })
        if ok then
            self.baselineFingerprint = PolicySchema.Fingerprint(self.draft)
            self.statusMessage = self.mode == "pregame"
                and "Staged for new world! Will activate automatically on world start."
                or "Applied Economy Policy live to world."
        else
            self.statusMessage = "Apply failed: " .. tostring(err)
        end
        return ok, err
    end
end

return Actions
