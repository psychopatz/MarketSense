-- Canonical persistence for MarketSense Economy Policies via PsychopatzCore.Storage:
--   1. Active world policy: PZS1 v2 shard `worlds/<uuid>/marketsense/policy.{a,b}.bin`
--   2. Local preset library: JSON files under `local/marketsense/presets/<slug>.json`
--   3. Pre-game staged policy: `local/marketsense/pending_policy.json`
-- Zero direct getModStorage() calls; Kahlua2-safe Lua 5.1.

local PC_Util = require "PsychopatzCore/Collections/PC_Util"
local Schema = require "MarketSense/Policy/MS_PolicySchema"
local StoreManager = require "PsychopatzCore/Storage/PsychopatzStoreManager"
local LocalStore = require "PsychopatzCore/Storage/PsychopatzLocalStore"
local Backend = require "PsychopatzCore/Storage/PsychopatzStorageBackend"
local Json = require "PsychopatzCore/Serialization/PsychopatzJson"

MarketSense = MarketSense or {}
MarketSense.PolicyStore = MarketSense.PolicyStore or {}

local Store = MarketSense.PolicyStore

Store.WORLD_STORE_ID = "marketsense.world_policy"
Store.NAMESPACE = "marketsense"
Store.WORLD_BASE_NAME = "policy"
Store.PENDING_REL_PATH = "pending_policy.json"
Store.PRESET_INDEX_REL_PATH = "presets/index.json"
Store.PRESETS_DIR = "presets"
Store.PRESET_FILE_HINT = "Zomboid/mod_storage/psychopatzcore/local/marketsense/presets/"

local SKIP_UNCHANGED_OPTS = { skipIfUnchanged = true }

local function _sortPresets(a, b)
    local la = string.lower(tostring(a.name or a.slug or ""))
    local lb = string.lower(tostring(b.name or b.slug or ""))
    if la ~= lb then return la < lb end
    return tostring(a.slug or "") < tostring(b.slug or "")
end

local function ensureWorldStoreRegistered()
    if not StoreManager.getStore(Store.WORLD_STORE_ID) then
        StoreManager.registerStore({
            storeId = Store.WORLD_STORE_ID,
            namespace = Store.NAMESPACE,
            scope = "world",
            baseName = Store.WORLD_BASE_NAME,
            schemaVersion = Schema.SCHEMA_VERSION,
            usesCatalog = false,
            priority = 65,
        })
    end
    return Store.WORLD_STORE_ID
end

function Store.Slugify(name)
    local text = tostring(name or "Preset")
    text = string.gsub(text, "[^%w_%-%s]+", "")
    text = string.gsub(text, "%s+", "_")
    text = string.gsub(text, "_+", "_")
    text = string.gsub(text, "^[_%-]+", "")
    text = string.gsub(text, "[_%-]+$", "")
    if text == "" then text = "preset" end
    if #text > 64 then text = string.sub(text, 1, 64) end
    return string.lower(text)
end

-- ============================================================================
-- 1. World-Scoped PZS1 Policy Shard (Server / SP Authoritative)
-- ============================================================================

local function encodeWorldPolicy(writer, policy)
    local clean = Schema.Sanitize(policy)
    local encoded = Json.Encode(clean, Schema.JSON_LIMITS)
    local sec = writer:beginSection(1, 0)
    sec:writeU16(Schema.SCHEMA_VERSION)
    sec:writeString(encoded or "{}")
end

local function decodeWorldPolicy(reader)
    local ver = reader:readU16()
    if ver ~= Schema.SCHEMA_VERSION then
        return nil
    end
    local jsonText = reader:readString()
    if type(jsonText) ~= "string" or jsonText == "" then
        return nil
    end
    local decoded = Json.Decode(jsonText, Schema.JSON_LIMITS)
    if type(decoded) ~= "table" then
        return nil
    end
    local clean = Schema.Sanitize(decoded)
    return clean
end

function Store.SaveWorldPolicy(policy)
    if not Backend.isAvailable() then
        return false, "storage_unavailable"
    end
    local storeId = ensureWorldStoreRegistered()
    local clean = Schema.Sanitize(policy)
    local ok, err = StoreManager.commitShard(storeId, nil, nil, function(writer)
        encodeWorldPolicy(writer, clean)
    end, SKIP_UNCHANGED_OPTS)
    if not ok then
        return false, err or "world_policy_commit_failed"
    end
    return true, clean
end

function Store.LoadWorldPolicy()
    if not Backend.isAvailable() then
        return nil, "storage_unavailable"
    end
    local storeId = ensureWorldStoreRegistered()
    local data, status = StoreManager.loadShard(storeId, nil, nil, decodeWorldPolicy)
    if type(data) ~= "table" then
        return nil, status or "missing"
    end
    return data, status
end

-- ============================================================================
-- 2. Pre-Game Pending Policy Staging (LocalStore)
-- ============================================================================

function Store.SavePending(policy)
    if not Backend.isAvailable() then
        return false, "storage_unavailable"
    end
    local clean = Schema.Sanitize(policy)
    return LocalStore.saveJson(Store.NAMESPACE, Store.PENDING_REL_PATH, clean, Schema.JSON_LIMITS)
end

function Store.LoadPending()
    if not Backend.isAvailable() then
        return nil, "storage_unavailable"
    end
    if not LocalStore.exists(Store.NAMESPACE, Store.PENDING_REL_PATH) then
        return nil, "missing"
    end
    local raw, err = LocalStore.loadJson(Store.NAMESPACE, Store.PENDING_REL_PATH, Schema.JSON_LIMITS)
    if type(raw) ~= "table" then
        return nil, err or "invalid_pending_policy"
    end
    local clean = Schema.Sanitize(raw)
    return clean
end

function Store.ClearPending()
    if not Backend.isAvailable() then return false end
    if not LocalStore.exists(Store.NAMESPACE, Store.PENDING_REL_PATH) then return true end
    return LocalStore.delete(Store.NAMESPACE, Store.PENDING_REL_PATH)
end

-- ============================================================================
-- 3. Local Named Preset Library (`local/marketsense/presets/<slug>.json`)
-- ============================================================================

local function loadPresetIndex()
    if not Backend.isAvailable() or not LocalStore.exists(Store.NAMESPACE, Store.PRESET_INDEX_REL_PATH) then
        return { version = 1, entries = {} }
    end
    local raw = LocalStore.loadJson(Store.NAMESPACE, Store.PRESET_INDEX_REL_PATH, Schema.JSON_LIMITS)
    if type(raw) ~= "table" or type(raw.entries) ~= "table" then
        return { version = 1, entries = {} }
    end
    return raw
end

local function savePresetIndex(index)
    return LocalStore.saveJson(Store.NAMESPACE, Store.PRESET_INDEX_REL_PATH, index, Schema.JSON_LIMITS)
end

function Store.SavePreset(name, policy)
    if not Backend.isAvailable() then
        return false, "storage_unavailable"
    end
    local clean = Schema.Sanitize(policy)
    local displayName = tostring(name or (clean.meta and clean.meta.name) or "Custom Preset")
    displayName = (string.gsub(displayName, "^%s*(.-)%s*$", "%1"))
    if displayName == "" then displayName = "Custom Preset" end
    clean.meta = clean.meta or {}
    clean.meta.name = displayName

    local slug = Store.Slugify(displayName)
    local relPath = Store.PRESETS_DIR .. "/" .. slug .. ".json"
    local ok, err = LocalStore.saveJson(Store.NAMESPACE, relPath, clean, Schema.JSON_LIMITS)
    if not ok then
        return false, err or "preset_write_failed"
    end

    local index = loadPresetIndex()
    local _, counts = Schema.DiffSummary(clean)
    index.entries[slug] = {
        slug = slug,
        name = displayName,
        author = tostring(clean.meta.author or ""),
        description = tostring(clean.meta.description or ""),
        updatedAt = tostring(clean.meta.updatedAt or ""),
        fingerprint = Schema.Fingerprint(clean),
        relPath = relPath,
        ruleCount = (counts.global or 0) + (counts.categories or 0) + (counts.subcategories or 0)
            + (counts.tags or 0) + (counts.mods or 0) + (counts.items or 0)
            + (counts.blacklist or 0) + (counts.whitelist or 0),
    }
    savePresetIndex(index)
    return true, slug, clean
end

function Store.LoadPreset(slugOrName)
    if not Backend.isAvailable() then
        return nil, "storage_unavailable"
    end
    local slug = Store.Slugify(slugOrName)
    local relPath = Store.PRESETS_DIR .. "/" .. slug .. ".json"
    if not LocalStore.exists(Store.NAMESPACE, relPath) then
        return nil, "preset_not_found"
    end
    local raw, err = LocalStore.loadJson(Store.NAMESPACE, relPath, Schema.JSON_LIMITS)
    if type(raw) ~= "table" then
        return nil, err or "preset_decode_failed"
    end
    local clean = Schema.Sanitize(raw)
    return clean
end

function Store.DeletePreset(slugOrName)
    if not Backend.isAvailable() then
        return false, "storage_unavailable"
    end
    local slug = Store.Slugify(slugOrName)
    local relPath = Store.PRESETS_DIR .. "/" .. slug .. ".json"
    LocalStore.delete(Store.NAMESPACE, relPath)
    local index = loadPresetIndex()
    index.entries[slug] = nil
    savePresetIndex(index)
    return true
end

function Store.ListPresets()
    if not Backend.isAvailable() then return {} end
    local index = loadPresetIndex()
    local bySlug = {}

    -- Also discover any user-dropped `.json` preset files placed directly into presets/.
    local files = LocalStore.list(Store.NAMESPACE, Store.PRESETS_DIR)
    for i = 1, #(files or {}) do
        local name = tostring(files[i] or "")
        if name ~= "index.json" and string.sub(name, -5) == ".json" then
            local slug = string.sub(name, 1, -6)
            if slug ~= "" and not index.entries[slug] then
                local loaded = Store.LoadPreset(slug)
                if type(loaded) == "table" then
                    bySlug[slug] = {
                        slug = slug,
                        name = (loaded.meta and loaded.meta.name) or slug,
                        author = (loaded.meta and loaded.meta.author) or "",
                        description = (loaded.meta and loaded.meta.description) or "",
                        updatedAt = (loaded.meta and loaded.meta.updatedAt) or "",
                        fingerprint = Schema.Fingerprint(loaded),
                        relPath = Store.PRESETS_DIR .. "/" .. name,
                    }
                end
            end
        end
    end

    for slug, meta in pairs(index.entries or {}) do
        local relPath = (type(meta) == "table" and meta.relPath) or (Store.PRESETS_DIR .. "/" .. slug .. ".json")
        if LocalStore.exists(Store.NAMESPACE, relPath) then
            bySlug[slug] = {
                slug = slug,
                name = tostring(meta.name or slug),
                author = tostring(meta.author or ""),
                description = tostring(meta.description or ""),
                updatedAt = tostring(meta.updatedAt or ""),
                fingerprint = tostring(meta.fingerprint or ""),
                ruleCount = tonumber(meta.ruleCount) or 0,
                relPath = relPath,
            }
        end
    end

    local out = {}
    for _, entry in pairs(bySlug) do
        out[#out + 1] = entry
    end
    PC_Util.sort(out, _sortPresets)
    return out
end

return Store
