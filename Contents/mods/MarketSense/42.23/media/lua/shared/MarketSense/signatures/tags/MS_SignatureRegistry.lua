-- Self-registering tag signature registry for MarketSense.
-- Preserves exact built-in root pipeline and fallback ordering while letting
-- expansions register new tag signatures for any root or the fallback pass.

local PC_Registry = require "PsychopatzCore/Collections/PC_Registry"
local PC_Util = require "PsychopatzCore/Collections/PC_Util"

MarketSense = MarketSense or {}
MarketSense.Signatures = MarketSense.Signatures or {}
MarketSense.Classifier = MarketSense.Classifier or {}

local SignatureRegistry = MarketSense.SignatureRegistry or {}
MarketSense.SignatureRegistry = SignatureRegistry

local function validateSig(entry)
    if type(entry.match) ~= "function" then
        return false, "match_must_be_function"
    end
    return true
end

local REG = PC_Registry.GetOrCreate("MarketSense.Signatures", {
    onDuplicate = "replace",
    orderBy = "order_asc",
    validate = validateSig,
    indexes = {
        roots = "roots",
    },
})

SignatureRegistry.Registry = REG

function SignatureRegistry.Register(id, spec, opts)
    opts = type(opts) == "table" and opts or {}
    if type(spec) ~= "table" then
        return false, "spec_must_be_table"
    end
    local entry = PC_Util.shallowCopy(spec)
    entry.id = tostring(id or entry.id or "")
    if entry.order == nil then entry.order = 50 end
    if entry.roots == nil then entry.roots = {} end
    if entry.fallback == nil then entry.fallback = true end
    local ok, res = REG:Register(entry.id, entry, opts)
    if ok and MarketSense.Signatures[entry.id] == nil then
        MarketSense.Signatures[entry.id] = entry
    end
    return ok, res
end

function SignatureRegistry.ForRoot(root)
    if root == nil or root == "" then return {} end
    return REG:ByIndex("roots", root)
end

function SignatureRegistry.AllFallback()
    local all = REG:List()
    local out = {}
    for i = 1, #all do
        if all[i].fallback ~= false then
            out[#out + 1] = all[i]
        end
    end
    return out
end

function SignatureRegistry.MatchEntry(entry, ctx)
    if type(entry) ~= "table" or type(entry.match) ~= "function" then
        return nil
    end
    if entry._owner == "MarketSense" then
        return entry.match(ctx)
    end
    local ok, res = REG:CallSafe(entry._id or entry.id, "match", ctx)
    if ok then return res end
    return nil
end

MarketSense.Classifier.RegisterSignature = SignatureRegistry.Register

return SignatureRegistry
