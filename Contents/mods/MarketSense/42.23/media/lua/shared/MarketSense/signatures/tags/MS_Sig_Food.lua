-- MarketSense Food signature facade and stage orchestrator.
local A = require "MarketSense/signatures/tags/MS_Sig_Food_Admission"
local Stages = require "MarketSense/signatures/tags/MS_Sig_Food_Stages"

MarketSense = MarketSense or {}
MarketSense.Signatures = MarketSense.Signatures or {}

local Signature = {}

function Signature.validateAdmission(ctx)
    if not ctx then
        return {
            accepted = false,
            reason = "missing_context",
            vetoHits = { "missing_context" },
            signalHits = {},
        }
    end
    return A.buildAdmission(ctx)
end

function Signature.match(ctx)
    if not ctx then
        return { matched = false, confidence = 0 }
    end

    local admission = Signature.validateAdmission(ctx)
    if admission.accepted ~= true then
        return { matched = false, confidence = 0, details = A.admissionDetails(admission) }
    end

    local prefix = A.perishablePrefix(ctx)
    local result = Stages.packageStage(ctx, admission)
    if result and result.matched then
        return result
    end

    if (ctx.foodTypeToken or "") == "noexplicit" and ctx.isSpice == true
        and (ctx.unhappy or 0) <= 5 and (ctx.hunger or 0) > 0
        and (ctx.eatTypeLower or "") ~= "glugfood"
        and (ctx.eatTypeLower or "") ~= "candrink" then
        return A.makeResult("FoodPreservedPickled", 0.89, "package", "food_pickled_fields", A.admissionDetails(admission))
    end
    if A.hasTagAlias(ctx, "preservedfood") then
        return A.makeResult("FoodPreserved", 0.89, "package", "food_preserved", A.admissionDetails(admission))
    end

    result = Stages.exactStage(ctx, prefix, admission)
    if result and result.matched then
        return result
    end

    result = Stages.namedStage(ctx, admission)
    if result and result.matched then
        return result
    end

    local suffix, source = Stages.recipeStage(ctx)
    if suffix then
        result = A.makeFoodResult(prefix, suffix, 0.86, "recipe", source, admission)
        if result and result.matched then
            return result
        end
    end

    suffix, source = Stages.tokenStage(ctx)
    if suffix then
        result = A.makeFoodResult(prefix, suffix, 0.78, "token", source, admission)
        if result and result.matched then
            return result
        end
    end

    if (ctx.eatTypeLower or "") == "2handbowl"
        or (ctx.eatTypeLower or "") == "bowl"
        or (ctx.eatTypeLower or "") == "plate"
        or (ctx.eatTypeLower or "") == "2hand" then
        return A.makeResult(prefix .. "Portion", 0.82, "fallback", "food_portion", A.admissionDetails(admission))
    end

    return A.makeResult(prefix, 0.70, "fallback", "food_generic", A.admissionDetails(admission))
end

MarketSense.Signatures.Food = Signature
return Signature
