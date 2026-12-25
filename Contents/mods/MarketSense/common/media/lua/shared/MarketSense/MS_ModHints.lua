-- Optional zero-boilerplate modder extension hook for MarketSense.
-- 99% of mods work automatically via ScriptItem:getModID() and getModInfoByID();
-- modders may optionally register display names or custom tag hints here.

MarketSense = MarketSense or {}
MarketSense.ModHints = MarketSense.ModHints or {
    byId = {},
    byLower = {},
}

local ModHints = MarketSense.ModHints

local function trim(value)
    if value == nil then return "" end
    return (tostring(value):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function normalizeKey(modId)
    local text = trim(modId)
    if string.sub(text, 1, 1) == "\\" then
        text = trim(string.sub(text, 2))
    end
    return text
end

function MarketSense.RegisterModHints(modId, hints)
    local id = normalizeKey(modId)
    if id == "" or type(hints) ~= "table" then
        return false
    end

    local record = {
        id = id,
        displayName = trim(hints.displayName) ~= "" and trim(hints.displayName) or nil,
        defaultCraft = trim(hints.defaultCraft) ~= "" and trim(hints.defaultCraft) or nil,
        tagHints = type(hints.tagHints) == "table" and hints.tagHints or nil,
    }

    ModHints.byId[id] = record
    ModHints.byLower[string.lower(id)] = record
    return true
end

function MarketSense.GetModHints(modId)
    local id = normalizeKey(modId)
    if id == "" then return nil end
    return ModHints.byId[id] or ModHints.byLower[string.lower(id)]
end

return ModHints
