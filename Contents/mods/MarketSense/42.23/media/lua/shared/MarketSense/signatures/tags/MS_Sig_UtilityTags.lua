require "MarketSense/MS_ItemSignals"
require "MarketSense/signatures/tags/MS_TagMapper"
require "MarketSense/MS_TagEvidence"

MarketSense = MarketSense or {}
MarketSense.Signatures = MarketSense.Signatures or {}

local Signals = MarketSense.ItemSignals
local TagMapper = MarketSense.TagMapper
local TagEvidence = MarketSense.TagEvidence

local function hasTag(ctx, token)
    return TagEvidence.has(ctx, token)
end

local function itemTypeIs(ctx, t)
    return (ctx.itemTypeToken or "") == t
end

local function displayIs(ctx, t)
    return (ctx.displayCategoryToken or "") == t
end

local Smoking = {}
function Smoking.match(ctx)
    if hasTag(ctx, "smokable") then
        return TagMapper.makeResult("Smoking", 0.92, { source = "smoking_tag" })
    end
    return { matched = false, confidence = 0 }
end
MarketSense.Signatures.Smoking = Smoking

local Electronics = {}
function Electronics.match(ctx)
    local evidence = Signals.electronicsToken(ctx)
    if not evidence then
        return { matched = false, confidence = 0 }
    end
    return TagMapper.makeResult(evidence.token, evidence.confidence, {
        source = evidence.source,
    })
end
MarketSense.Signatures.Electronics = Electronics

local Building = {}
function Building.match(ctx)
    local evidence = Signals.buildingToken(ctx)
    if not evidence then
        return { matched = false, confidence = 0 }
    end
    return TagMapper.makeResult(evidence.token, evidence.confidence, {
        source = evidence.source,
    })
end
MarketSense.Signatures.Building = Building

local Memento = {}
function Memento.match(ctx)
    if hasTag(ctx, "ismemento") and not itemTypeIs(ctx, "container") then
        return TagMapper.makeResult("Memento", 0.90, { source = "memento_tag" })
    end
    return { matched = false, confidence = 0 }
end
MarketSense.Signatures.Memento = Memento

local Medical = {}
function Medical.match(ctx)
    if displayIs(ctx, "firstaid") or displayIs(ctx, "bandage") or displayIs(ctx, "medical") then
        return TagMapper.makeResult("FirstAid", 0.92, { source = "medical_display" })
    end
    if (tonumber(ctx.bandagePower) or 0) > 0
        or (tonumber(ctx.reduceInfectionPower) or 0) > 0
        or (tonumber(ctx.alcoholPower) or 0) > 0 then
        return TagMapper.makeResult("FirstAid", 0.87, { source = "medical_props" })
    end
    return { matched = false, confidence = 0 }
end
MarketSense.Signatures.Medical = Medical

return {
    Smoking = Smoking,
    Electronics = Electronics,
    Building = Building,
    Memento = Memento,
    Medical = Medical,
}
