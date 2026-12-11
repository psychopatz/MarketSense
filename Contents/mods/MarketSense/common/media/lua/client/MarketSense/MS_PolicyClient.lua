-- Client-side MarketSense Economy Policy sync & submission bridge over
-- PsychopatzCore.Transport. Works identically in SP (loopback), Coop Host,
-- and Dedicated MP.

require "MarketSense/MS_PublicAPI"

local RuntimeRole = require "PsychopatzCore/Runtime/PC_RuntimeRole"
local Transport = require "PsychopatzCore/Runtime/PC_Transport"
local PolicySchema = require "MarketSense/Policy/MS_PolicySchema"
local PolicyStore = require "MarketSense/Policy/MS_PolicyStore"
local PolicyEngine = require "MarketSense/Policy/MS_PolicyEngine"

MarketSense = MarketSense or {}
MarketSense.PolicyClient = MarketSense.PolicyClient or {}

local Client = MarketSense.PolicyClient

Client.MODULE = "MarketSense"
Client.CMD_REQUEST = "RequestPolicy"
Client.CMD_APPLY = "ApplyPolicy"
Client.CMD_RESET = "ResetPolicy"
Client.CMD_SYNC = "PolicySync"
Client.CMD_RESULT = "PolicyResult"

Client._hooksInstalled = Client._hooksInstalled == true
Client._synced = Client._synced == true
Client._lastResult = Client._lastResult or nil
Client._listeners = Client._listeners or {}

local function notifyListeners(eventName, payload)
    for _, fn in pairs(Client._listeners) do
        if type(fn) == "function" then
            pcall(fn, eventName, payload)
        end
    end
end

function Client.AddListener(id, fn)
    if type(id) ~= "string" or id == "" or type(fn) ~= "function" then return false end
    Client._listeners[id] = fn
    return true
end

function Client.RemoveListener(id)
    Client._listeners[tostring(id or "")] = nil
    return true
end

function Client.CanEditLiveWorld(player)
    if RuntimeRole.IsSinglePlayer() then return true end
    if RuntimeRole.IsCoopHost and RuntimeRole.IsCoopHost() == true then return true end
    player = player or (type(getPlayer) == "function" and getPlayer() or nil)
        or (type(getSpecificPlayer) == "function" and getSpecificPlayer(0) or nil)
    if not player then return false end
    local dbg = PsychopatzCore and PsychopatzCore.Debug or nil
    if dbg and type(dbg.IsAdmin) == "function" and dbg.IsAdmin(player) == true then
        return true
    end
    if dbg and type(dbg.CanUse) == "function" and dbg.CanUse(player) == true then
        return true
    end
    if type(player.getRole) == "function" and Capability and Capability.SandboxOptions then
        local okRole, role = pcall(player.getRole, player)
        if okRole and role and type(role.hasCapability) == "function" then
            local okCap, allowed = pcall(role.hasCapability, role, Capability.SandboxOptions)
            if okCap and allowed == true then return true end
        end
    end
    if type(player.getAccessLevel) == "function" then
        if string.lower(tostring(player:getAccessLevel() or "")) == "admin" then
            return true
        end
    end
    return false
end

function Client.RequestSync()
    if not RuntimeRole.HasLocalClient() then return false end
    return Transport.SendToAuthority(Client.MODULE, Client.CMD_REQUEST, {})
end

function Client.SubmitApply(policy, opts)
    opts = type(opts) == "table" and opts or {}
    local clean = PolicySchema.Sanitize(policy)
    if opts.preGame == true then
        local ok, err = PolicyStore.SavePending(clean)
        if ok then
            PolicyEngine.ApplyPolicy(clean, { skipCatalogRefresh = true })
            notifyListeners("staged", { policy = clean })
        end
        return ok, err
    end
    if not Client.CanEditLiveWorld() then
        return false, "admin_required"
    end
    return Transport.SendToAuthority(Client.MODULE, Client.CMD_APPLY, {
        policy = clean,
    }, nil, { immediate = RuntimeRole.IsSinglePlayer() })
end

function Client.SubmitReset(opts)
    return Client.SubmitApply(PolicySchema.NewEmpty(), opts)
end

function Client.HandleSync(payload)
    if type(payload) ~= "table" or type(payload.policy) ~= "table" then return false end
    -- On SP/Host where authority already applied this exact fingerprint, avoid duplicate pass.
    if RuntimeRole.HasServerAuthority()
        and payload.fingerprint == PolicyEngine.GetFingerprint()
        and Client._synced
    then
        notifyListeners("sync", payload)
        return true
    end
    PolicyEngine.ApplyPolicy(payload.policy)
    Client._synced = true
    notifyListeners("sync", payload)
    return true
end

function Client.HandleResult(payload)
    Client._lastResult = payload
    notifyListeners("result", payload)
    return true
end

function Client.ResetSession()
    Client._synced = false
    Client._lastResult = nil
    return true
end

function Client.InstallHooks()
    if Client._hooksInstalled then return true end
    Client._hooksInstalled = true

    Transport.RegisterClientHandler(Client.MODULE, Client.CMD_SYNC, function(payload)
        Client.HandleSync(payload)
    end)
    Transport.RegisterClientHandler(Client.MODULE, Client.CMD_RESULT, function(payload)
        Client.HandleResult(payload)
    end)

    if Events then
        if Events.OnCreatePlayer and type(Events.OnCreatePlayer.Add) == "function" then
            Events.OnCreatePlayer.Add(function()
                if RuntimeRole.IsPureClient() then
                    Client.RequestSync()
                end
            end)
        end
        if Events.OnMainMenuEnter and type(Events.OnMainMenuEnter.Add) == "function" then
            Events.OnMainMenuEnter.Add(Client.ResetSession)
        end
        if Events.OnResetLua and type(Events.OnResetLua.Add) == "function" then
            Events.OnResetLua.Add(Client.ResetSession)
        end
    end
    return true
end

Client.InstallHooks()

return Client
