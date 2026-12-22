-- Single-authority server handler for MarketSense Economy Policy persistence
-- and SP/MP replication over PsychopatzCore.Transport.
-- Pure MP clients exit immediately.

if PsychopatzCore and PsychopatzCore.RuntimeRole
    and not PsychopatzCore.RuntimeRole.AllowsServerCode()
then
    return
end

require "MarketSense/MS_PublicAPI"

local RuntimeRole = require "PsychopatzCore/Runtime/PC_RuntimeRole"
local Transport = require "PsychopatzCore/Runtime/PC_Transport"
local WorldReadiness = require "PsychopatzCore/Runtime/PC_WorldReadiness"
local PolicySchema = require "MarketSense/Policy/MS_PolicySchema"
local PolicyStore = require "MarketSense/Policy/MS_PolicyStore"
local PolicyEngine = require "MarketSense/Policy/MS_PolicyEngine"

MarketSense = MarketSense or {}
MarketSense.PolicyServer = MarketSense.PolicyServer or {}

local Server = MarketSense.PolicyServer

Server.MODULE = "MarketSense"
Server.CMD_REQUEST = "RequestPolicy"
Server.CMD_APPLY = "ApplyPolicy"
Server.CMD_RESET = "ResetPolicy"
Server.CMD_SYNC = "PolicySync"
Server.CMD_RESULT = "PolicyResult"

Server._loadedForWorld = Server._loadedForWorld == true
Server._hooksInstalled = Server._hooksInstalled == true

local function hasCapability(player, capName)
    if not player or type(player.getRole) ~= "function" then return false end
    local okRole, role = pcall(player.getRole, player)
    if not okRole or not role or type(role.hasCapability) ~= "function" then return false end
    local cap = Capability and Capability[capName] or nil
    if not cap then return false end
    local okCap, allowed = pcall(role.hasCapability, role, cap)
    return okCap and allowed == true
end

function Server.CanEditPolicy(player)
    if RuntimeRole.IsSinglePlayer() then
        return true
    end
    if not player then
        return false
    end
    local dbg = PsychopatzCore and PsychopatzCore.Debug or nil
    if dbg and type(dbg.IsAdmin) == "function" and dbg.IsAdmin(player) == true then
        return true
    end
    if dbg and type(dbg.CanUse) == "function" and dbg.CanUse(player) == true then
        return true
    end
    if hasCapability(player, "SandboxOptions") then
        return true
    end
    if type(player.getAccessLevel) == "function" then
        local level = string.lower(tostring(player:getAccessLevel() or ""))
        if level == "admin" then return true end
    end
    return false
end

local function buildSyncPayload(policy, reason)
    local clean = PolicySchema.Sanitize(policy or PolicyEngine.GetActivePolicy())
    return {
        policy = clean,
        revision = PolicyEngine.GetRevision(),
        fingerprint = PolicyEngine.GetFingerprint(),
        reason = tostring(reason or "sync"),
    }
end

function Server.SendSyncToPlayer(player, reason)
    if not RuntimeRole.HasServerAuthority() then return false end
    return Transport.SendToClient(
        player,
        Server.MODULE,
        Server.CMD_SYNC,
        buildSyncPayload(PolicyEngine.GetActivePolicy(), reason)
    )
end

function Server.BroadcastSync(reason)
    if not RuntimeRole.HasServerAuthority() then return 0 end
    local payload = buildSyncPayload(PolicyEngine.GetActivePolicy(), reason)
    return Transport.BroadcastToPlayers(nil, Server.MODULE, Server.CMD_SYNC, payload)
end

function Server.HydrateWorldPolicy()
    if not RuntimeRole.HasServerAuthority() then return false, "not_authority" end
    if Server._loadedForWorld then return true, "already_loaded" end
    Server._loadedForWorld = true

    local worldPolicy = PolicyStore.LoadWorldPolicy()
    if type(worldPolicy) == "table" then
        PolicyEngine.ApplyPolicy(worldPolicy)
        Server.BroadcastSync("world_loaded")
        return true, "loaded_world_shard"
    end

    -- New world (no world shard yet): adopt pre-game staged pending_policy.json if present.
    local pending = PolicyStore.LoadPending()
    if type(pending) == "table" then
        PolicyEngine.ApplyPolicy(pending)
        PolicyStore.SaveWorldPolicy(pending)
        PolicyStore.ClearPending()
        Server.BroadcastSync("adopted_pending")
        return true, "adopted_pending"
    end

    PolicyEngine.ApplyPolicy(PolicySchema.NewEmpty())
    return true, "default"
end

function Server.HandleRequest(player)
    if not Server._loadedForWorld then
        Server.HydrateWorldPolicy()
    end
    Server.SendSyncToPlayer(player, "requested")
    return true
end

function Server.HandleApply(player, payload)
    if not Server.CanEditPolicy(player) then
        Transport.SendToClient(player, Server.MODULE, Server.CMD_RESULT, {
            ok = false,
            reason = "admin_required",
        })
        return false, "admin_required"
    end
    local rawPolicy = type(payload) == "table" and (payload.policy or payload) or nil
    if type(rawPolicy) ~= "table" then
        Transport.SendToClient(player, Server.MODULE, Server.CMD_RESULT, {
            ok = false,
            reason = "invalid_policy_payload",
        })
        return false, "invalid_policy_payload"
    end

    local okApply, clean, warnings = PolicyEngine.ApplyPolicy(rawPolicy)
    if not okApply then
        Transport.SendToClient(player, Server.MODULE, Server.CMD_RESULT, {
            ok = false,
            reason = "apply_failed",
        })
        return false, "apply_failed"
    end

    local saved, saveErr = PolicyStore.SaveWorldPolicy(clean)
    Server.BroadcastSync("admin_applied")
    Transport.SendToClient(player, Server.MODULE, Server.CMD_RESULT, {
        ok = true,
        saved = saved == true,
        saveWarning = saved ~= true and tostring(saveErr or "") or nil,
        revision = PolicyEngine.GetRevision(),
        fingerprint = PolicyEngine.GetFingerprint(),
        warnings = warnings,
    })
    return true, clean
end

function Server.HandleReset(player)
    return Server.HandleApply(player, { policy = PolicySchema.NewEmpty() })
end

function Server.ResetSession()
    Server._loadedForWorld = false
    return true
end

function Server.InstallHooks()
    if Server._hooksInstalled then return true end
    if not RuntimeRole.AllowsServerCode() then return false end
    Server._hooksInstalled = true

    Transport.RegisterServerHandler(Server.MODULE, Server.CMD_REQUEST, function(player)
        Server.HandleRequest(player)
    end)
    Transport.RegisterServerHandler(Server.MODULE, Server.CMD_APPLY, function(player, args)
        Server.HandleApply(player, args)
    end)
    Transport.RegisterServerHandler(Server.MODULE, Server.CMD_RESET, function(player)
        Server.HandleReset(player)
    end)

    if WorldReadiness and type(WorldReadiness.OnPersistenceLoaded) == "function" then
        WorldReadiness.OnPersistenceLoaded("marketsense.policy_server.hydrate", function()
            Server.HydrateWorldPolicy()
        end, 16)
    end

    if Events then
        if Events.OnMainMenuEnter and type(Events.OnMainMenuEnter.Add) == "function" then
            Events.OnMainMenuEnter.Add(Server.ResetSession)
        end
        if Events.OnResetLua and type(Events.OnResetLua.Add) == "function" then
            Events.OnResetLua.Add(Server.ResetSession)
        end
    end
    return true
end

Server.InstallHooks()

return Server
