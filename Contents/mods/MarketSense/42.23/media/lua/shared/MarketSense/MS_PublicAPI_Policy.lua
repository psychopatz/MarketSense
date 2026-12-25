-- MarketSense PublicAPI policy, preset, and modifier registration hooks.
local PolicySchema = require "MarketSense/Policy/MS_PolicySchema"
local PolicyStore = require "MarketSense/Policy/MS_PolicyStore"
local PolicyEngine = require "MarketSense/Policy/MS_PolicyEngine"

local PublicPolicy = {}

function PublicPolicy.attach(API, deps)
    local Cache = deps.Cache
    local RuntimeRules = deps.RuntimeRules
    local MarketModifiers = deps.MarketModifiers
    local getLiveCatalogEntry = deps.getLiveCatalogEntry
    local invalidatePricingViews = deps.invalidatePricingViews

    function API.GetRuntimeRules()
        return RuntimeRules and RuntimeRules.getRules and RuntimeRules.getRules() or {}
    end

    function API.GetPolicy()
        return PolicyEngine.GetActivePolicy()
    end

    function API.GetPolicyRevision()
        return PolicyEngine.GetRevision()
    end

    function API.GetPolicyFingerprint()
        return PolicyEngine.GetFingerprint()
    end

    function API.ApplyPolicy(policy, options)
        return PolicyEngine.ApplyPolicy(policy, options)
    end

    function API.ResetPolicy(options)
        return PolicyEngine.ResetPolicy(options)
    end

    function API.ExportPolicyShareCode(policy)
        return PolicySchema.EncodeShareCode(policy or PolicyEngine.GetActivePolicy())
    end

    function API.ImportPolicyShareCode(shareCode, applyNow)
        local decoded, err, warnings = PolicySchema.DecodeShareCode(shareCode)
        if not decoded then return nil, err end
        if applyNow == true then
            PolicyEngine.ApplyPolicy(decoded)
        end
        return decoded, nil, warnings
    end

    function API.PreviewPolicyForItem(fullType, draftPolicy)
        local entry = getLiveCatalogEntry(fullType)
        if not entry then return nil, "item_not_found" end
        return PolicyEngine.PreviewEntry(entry, draftPolicy)
    end

    function API.SavePreset(name, policy)
        return PolicyStore.SavePreset(name, policy or PolicyEngine.GetActivePolicy())
    end

    function API.LoadPreset(slugOrName)
        return PolicyStore.LoadPreset(slugOrName)
    end

    function API.ListPresets()
        return PolicyStore.ListPresets()
    end

    function API.DeletePreset(slugOrName)
        return PolicyStore.DeletePreset(slugOrName)
    end

    function API.RegisterMarketTagModifier(tag, rule)
        if not MarketModifiers or type(MarketModifiers.registerTag) ~= "function" then
            return nil
        end
        local result = MarketModifiers.registerTag(tag, rule)
        invalidatePricingViews(Cache)
        return result
    end

    function API.RegisterMarketCategoryModifier(category, rule)
        if not MarketModifiers or type(MarketModifiers.registerCategory) ~= "function" then
            return nil
        end
        local result = MarketModifiers.registerCategory(category, rule)
        invalidatePricingViews(Cache)
        return result
    end

    function API.RegisterMarketSubcategoryModifier(subcategory, rule)
        if not MarketModifiers or type(MarketModifiers.registerSubcategory) ~= "function" then
            return nil
        end
        local result = MarketModifiers.registerSubcategory(subcategory, rule)
        invalidatePricingViews(Cache)
        return result
    end

    function API.RegisterMarketItemModifier(fullType, rule)
        if not MarketModifiers or type(MarketModifiers.registerItem) ~= "function" then
            return nil
        end
        local result = MarketModifiers.registerItem(fullType, rule)
        invalidatePricingViews(Cache)
        return result
    end

    function API.ApplyRuntimeRule(ruleTable)
        if RuntimeRules and RuntimeRules.apply then
            local applied = RuntimeRules.apply(ruleTable)
            if applied then
                Cache.clear()
                if MarketSense.ItemsRegistry and MarketSense.ItemsRegistry.state then
                    MarketSense.ItemsRegistry.state.loaded = false
                    MarketSense.ItemsRegistry.state.catalog = nil
                    MarketSense.ItemsRegistry.state.knownSnapshot = nil
                    MarketSense.ItemsRegistry.state.rebuildPending = true
                    MarketSense.ItemsRegistry.state.deferredRebuild = true
                    MarketSense.ItemsRegistry.state.rebuildReason = "runtime-rule-change"
                end
                if MarketSense.Config then
                    MarketSense.Config.MasterList = {}
                end
                if MarketSense.ItemsRegistry
                    and type(MarketSense.ItemsRegistry.scheduleRebuild) == "function"
                then
                    MarketSense.ItemsRegistry.scheduleRebuild("runtime-rule-change")
                end
            end
            return applied
        end
    end
end

return PublicPolicy
