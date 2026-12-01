-- Net: network action set and payload validators shared by client and server.
-- InputCommand (client -> server): (gen: number, seq: number, action: string, payload: table)
-- StateUpdate (server -> owning client): (kind: string, data: table) kinds: Full, Ack, Reject,
--   Correction, Impulse, GrappleReleased, SlamResolved, SlamAborted, BoopResult
--   Params, Effect, EffectEnd, Cooldown
-- WorldEvent (server -> clients): (kind: string, data: table) kinds: Boop, SlamImpact
-- HubCommand (client -> server): (action: string, payload: table) actions: Interact, LeaveQueue, LeaveMatch
-- MatchUpdate (server -> queued players / participants): (kind: string, data: table)
--   kinds: queue, queueLeft, match, matchEnded
local Net = {}

Net.Actions = table.freeze({
	Move = true, -- continuous intent, coalesced to MoveSendRate
	Jump = true,
	Form = true,
	GrappleFire = true,
	GrappleRelease = true,
	Slam = true,
	SlamLand = true,
	BoopReport = true,
	FireballCancel = true, -- owner-reported downgrade only (hard reversal); the server never upgrades from it
	DebugHero = true, -- Studio sandbox only: respawn with a sandboxOnly hero definition -- attacker's predicted contact: { hitId, target (Model), attPos, tgtPos, attVel }
	Ability = true, -- generic slot activation for abilities without client prediction
	MoveDummySpawn = true, -- sandbox G bind: { pos } move the movable practice dummy's spawn point (sandbox only)
	-- Studio-only test actions (ignored unless RunService:IsStudio())
	DebugHold = true,
	DebugRelease = true,
	DebugRespawn = true,
})

Net.WORLD_LIMIT = 50000

local function finite(x: any): boolean
	return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end
Net.finite = finite

function Net.vec(v: any, maxMag: number?): boolean
	if typeof(v) ~= "Vector3" then
		return false
	end
	if not (finite(v.X) and finite(v.Y) and finite(v.Z)) then
		return false
	end
	if maxMag and v.Magnitude > maxMag then
		return false
	end
	return true
end

return table.freeze(Net)
