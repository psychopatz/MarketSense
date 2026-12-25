-- Flat token taxonomy facade for MarketSense TagMapper.
local TOKEN_TO_ROOT = require "MarketSense/signatures/tags/MS_TagMapper_Roots"
local TOKEN_PARENTS = require "MarketSense/signatures/tags/MS_TagMapper_Parents"

MarketSense = MarketSense or {}
MarketSense.TagMapper = MarketSense.TagMapper or {}

local TagMapper = MarketSense.TagMapper

function TagMapper.categoryFromPrimary(token)
    local text = tostring(token or "")
    if text == "" then return "Misc" end
    return TOKEN_TO_ROOT[text] or "Misc"
end

function TagMapper.getParents(token)
    local text = tostring(token or "")
    if text == "" then return {} end
    local parents = TOKEN_PARENTS[text] or {}
    local root = TOKEN_TO_ROOT[text]
    if root and root ~= text then
        local rootAlreadyIn = false
        for _, p in ipairs(parents) do
            if p == root then rootAlreadyIn = true; break end
        end
        if not rootAlreadyIn then
            local result = {}
            for _, p in ipairs(parents) do result[#result + 1] = p end
            result[#result + 1] = root
            return result
        end
    end
    return parents
end

function TagMapper.expandPrimary(token)
    local text = tostring(token or "")
    if text == "" then return {} end
    local result = { text }
    local seen = { [text] = true }
    for _, parent in ipairs(TagMapper.getParents(text)) do
        if not seen[parent] then
            result[#result + 1] = parent
            seen[parent] = true
        end
    end
    return result
end

function TagMapper.makeResult(displayCat, confidence, details)
    if not displayCat or displayCat == "" then return nil end
    local root = TOKEN_TO_ROOT[displayCat] or "Misc"
    return {
        matched    = true,
        confidence = confidence or 0.85,
        displayCat = displayCat,
        primary    = displayCat,
        category   = root,
        tags       = { displayCat },
        details    = details or {},
    }
end

function TagMapper.isKnown(token)
    return TOKEN_TO_ROOT[tostring(token or "")] ~= nil
end

function TagMapper.toTag(token)
    return token
end

local LIQUID_HIERARCHY = {
    LiquidBeverage        = { "Beverage", "Beverage" },
    LiquidWater           = { "Water", "Water" },
    LiquidTaintedWater    = { "Water", "TaintedWater" },
    LiquidCarbonatedWater = { "Water", "CarbonatedWater" },
    LiquidSoda            = { "Soda", "Soda" },
    LiquidJuice           = { "Juice", "Juice" },
    LiquidSyrup           = { "Beverage", "Syrup" },
    LiquidMilk            = { "Dairy", "Milk" },
    LiquidCoffee          = { "Coffee", "Coffee" },
    LiquidTea             = { "Tea", "Tea" },
    LiquidAlcohol         = { "Alcohol", "Alcohol" },
    LiquidBeer            = { "Alcohol", "Beer" },
    LiquidWine            = { "Alcohol", "Wine" },
    LiquidBlood           = { "Blood", "Blood" },
    LiquidAnimalBlood     = { "Blood", "AnimalBlood" },
    LiquidAnimalGrease    = { "Animal", "Grease" },
    LiquidFuel            = { "Fuel", "Fuel" },
    LiquidDye             = { "Industrial", "Dye" },
    LiquidHairDye         = { "Industrial", "HairDye" },
    LiquidChemical        = { "Industrial", "Chemical" },
    LiquidMedical         = { "Medical", "Medical" },
    LiquidIndustrial      = { "Industrial", "Industrial" },
    LiquidUnknown         = { "Unknown", "Unknown" },
}

function TagMapper.getDefinition(token)
    local text = tostring(token or "")
    local root = TOKEN_TO_ROOT[text] or "Misc"

    if text == root then
        return {
            root          = root,
            token         = text,
            subcategory   = "General",
            leaf          = "General",
            primaryPrefix = root .. ".General",
            path          = root .. "/General.txt",
            parents       = TagMapper.getParents(text),
        }
    end

    -- ContainerBag is a branch token so variants render as Container > Bag > X.
    if text == "ContainerBag" then
        return {
            root          = "Container",
            token         = text,
            subcategory   = "Bag",
            leaf          = "Bag",
            primaryPrefix = "Container.Bag",
            path          = "Container/Bag.txt",
            parents       = TagMapper.getParents(text),
        }
    end

    if root == "Food" and string.sub(text, 1, 8) == "Beverage" then
        local leaf = string.sub(text, 9)
        if leaf == "" then leaf = "Beverage" end
        local primaryPrefix = "Food.Beverage"
        local path = "Food/Beverage.txt"
        if leaf ~= "Beverage" then
            primaryPrefix = primaryPrefix .. "." .. leaf
            path = "Food/Beverage/" .. leaf .. ".txt"
        end
        return {
            root          = root,
            token         = text,
            subcategory   = "Beverage",
            leaf          = leaf,
            primaryPrefix = primaryPrefix,
            path          = path,
            parents       = TagMapper.getParents(text),
        }
    end

    if root == "Liquid" then
        local selected = LIQUID_HIERARCHY[text] or { "Unknown", "Unknown" }
        return {
            root          = root,
            token         = text,
            subcategory   = selected[1],
            leaf          = selected[2],
            primaryPrefix = root .. "." .. selected[1] .. "." .. selected[2],
            path          = root .. "/" .. selected[1] .. "/" .. selected[2] .. ".txt",
            parents       = TagMapper.getParents(text),
        }
    end

    local function stripRootPrefix(value)
        local input = tostring(value or "")
        if #root < #input and string.sub(input, 1, #root) == root then
            return string.sub(input, #root + 1)
        end
        return input
    end

    local subcategory = "Root"
    local directParents = TOKEN_PARENTS[text]
    if directParents and directParents[1] then
        local firstParent = directParents[1]
        if firstParent ~= root and TOKEN_TO_ROOT[firstParent] == root then
            local strippedParent = stripRootPrefix(firstParent)
            subcategory = strippedParent ~= "" and strippedParent or "Root"
        end
    end
    if subcategory == "Root" then
        local strippedSelf = stripRootPrefix(text)
        subcategory = strippedSelf ~= "" and strippedSelf or root
    end

    local leaf = text
    local fullPrefix = root .. (subcategory ~= "Root" and subcategory or "")
    if #fullPrefix < #text and string.sub(text, 1, #fullPrefix) == fullPrefix then
        local stripped = string.sub(text, #fullPrefix + 1)
        leaf = (stripped ~= "" and stripped) or text
    elseif subcategory ~= "Root" and #subcategory < #text and string.sub(text, 1, #subcategory) == subcategory then
        local stripped = string.sub(text, #subcategory + 1)
        leaf = (stripped ~= "" and stripped) or text
    elseif #root < #text and string.sub(text, 1, #root) == root then
        local stripped = string.sub(text, #root + 1)
        leaf = (stripped ~= "" and stripped) or text
    end
    if leaf == "" then
        leaf = subcategory
    end

    local primaryPrefix = root .. "." .. subcategory
    local path = root .. "/" .. subcategory .. ".txt"
    if leaf ~= subcategory then
        primaryPrefix = primaryPrefix .. "." .. leaf
        path = root .. "/" .. subcategory .. "/" .. leaf .. ".txt"
    end

    return {
        root          = root,
        token         = text,
        subcategory   = subcategory,
        leaf          = leaf,
        primaryPrefix = primaryPrefix,
        path          = path,
        parents       = TagMapper.getParents(text),
    }
end

return TagMapper
