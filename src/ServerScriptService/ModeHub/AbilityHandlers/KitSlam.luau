-- Handler kit.slam: clearance is evaluated before any lift; one landing pulse per accepted slam ID.
-- The horizontal speed carried into the slam is recorded as `bank` for rule hooks (Banked Toll).
local H = { id = "kit.slam", actions = { Slam = "activate", SlamLand = "followup" } }

function H.reset(_api, s)
	s.slam = nil
end

local function setSlamming(s, v: boolean)
	if s.model then
		s.model:SetAttribute("Slamming", v)
	end
end

function H.resolve(api, s, point: Vector3, source: string)
	local Ctx, Units = api.Ctx, api.Ctx.Units
	local slam = s.slam
	if not slam or slam.resolved then
		return
	end
	slam.resolved = true
	s.slam = nil
	local ability = s.kit.byHandler["kit.slam"]
	local endsAt = api.Service.startCooldown(s, ability)
	setSlamming(s, false)
	local victims = Ctx.hooks.slamPulse(s, slam.id, point, slam.bank)
	Ctx.send(s, "SlamResolved", { gen = s.gen, slamId = slam.id, cooldownEnd = endsAt, abilityId = ability.id })
	Ctx.event("SlamImpact", {
		player = s.name,
		slamId = slam.id,
		source = source,
		victims = victims,
		bank_ms = Units.toMeters(slam.bank or 0),
		srvMaxUp_ms = Units.toMeters(slam.srvMaxUp),
		srvMinDown_ms = Units.toMeters(slam.srvMinDown),
	})
end

function H.abort(api, s, reason: string)
	local slam = s.slam
	if not slam then
		return
	end
	s.slam = nil
	local ability = s.kit.byHandler["kit.slam"]
	local endsAt = api.Service.startCooldown(s, ability)
	setSlamming(s, false)
	api.Ctx.send(s, "SlamAborted", { gen = s.gen, slamId = slam.id, reason = reason, cooldownEnd = endsAt, abilityId = ability.id })
	api.Ctx.event("SlamAborted", { player = s.name, slamId = slam.id, reason = reason })
end

function H.onAction(api, s, ability, action, seq, payload)
	local Ctx, Logic, Net, Units = api.Ctx, api.Ctx.Logic, api.Ctx.Net, api.Ctx.Units
	local P = s.P
	if action == "SlamLand" then
		local slam = s.slam
		if not slam or slam.phase == "lift" then
			return
		end
		if payload.slamId ~= nil and payload.slamId ~= slam.id then
			return
		end
		local pos = payload.pos
		if not Net.vec(pos, Net.WORLD_LIMIT) or not api.Authority.claimOk(s, pos) then
			return
		end
		local pr = Logic.probe(pos, Logic.formRadius(s.form, P), api.rayParams, P.SlamLandProbe)
		if pr and pr.normal.Y >= math.cos(math.rad(P.MaxWalkSlopeDeg)) and math.abs(pr.clearance) <= P.GroundProbeExtra then
			H.resolve(api, s, pr.position, "client")
		end
		return
	end
	local function rej(reason: string, clearance: number?)
		Ctx.reject(s, seq, action, reason, { clearance_m = clearance and Units.toMeters(clearance) })
	end
	if s.form ~= "Roll" then
		return rej("form")
	end
	if s.slam then
		return rej("active")
	end
	if not api.Service.ready(s, ability) then
		return rej("cooldown")
	end
	local pos = payload.pos
	if not Net.vec(pos, Net.WORLD_LIMIT) then
		return rej("bad")
	end
	if not api.Authority.claimOk(s, pos) then
		return rej("claim")
	end
	local r = Logic.formRadius(s.form, P)
	local pr = Logic.probe(pos, r, api.rayParams, P.SlamProbeMax)
	local clearance = if pr then pr.clearance else nil
	local ok, reason = Logic.slamClearanceOk(clearance, P)
	local recovery = false
	if not ok and not pr and Net.vec(payload.dir, 1.01) then
		local flat = Logic.horizontal(payload.dir)
		if flat.Magnitude > 0.99 and not Logic.groundProbe(pos, r, api.rayParams, P.GroundProbeExtra) then
			recovery = Logic.recoveryCheck(pos, flat.Unit, r, api.rayParams, P).ok
		end
	end
	if not ok and not recovery then
		return rej(reason, clearance)
	end
	Ctx.slamCounter += 1
	local id = Ctx.slamCounter
	local t = os.clock()
	local bank = Logic.horizontal(if s.lastGood then s.lastGood.vel else Vector3.zero).Magnitude
	s.slam = { id = id, recovery = recovery, phase = "lift", t0 = t, seq = seq, clearance = clearance, bank = bank, srvMaxUp = -math.huge, srvMinDown = math.huge }
	if s.grapple then
		api.Service.handler("kit.grapple").release(api, s, "slam")
	end
	setSlamming(s, true)
	api.Authority.grant(s, math.abs(P.SlamLiftSpeed) + math.abs(P.SlamDescentSpeed), t - 0.3, t + P.SlamLiftTime + P.SlamDescentTimeout, "slam", "vertical")
	Ctx.ack(s, seq, action, { slamId = id, clearance_m = clearance and Units.toMeters(clearance), abilityId = ability.id })
	Ctx.event("SlamAccept", { player = s.name, slamId = id, recovery = recovery, clearance_m = clearance and Units.toMeters(clearance), bank_ms = Units.toMeters(bank) })
end

function H.step(api, s, _ability, _now)
	local slam = s.slam
	if not slam or not s.root then
		return
	end
	if os.clock() < (s.knockUntil or 0) or api.Effects.active(s, "stun") then
		H.abort(api, s, "interrupted")
		return
	end
	local Logic, P = api.Ctx.Logic, s.P
	local t = os.clock()
	local vy = s.root.AssemblyLinearVelocity.Y
	slam.srvMaxUp = math.max(slam.srvMaxUp, vy)
	if slam.phase == "lift" then
		if t - slam.t0 >= (if slam.recovery then P.SlamRecoverSurgeTime else P.SlamLiftTime) then
			slam.phase = "descent"
			slam.tDesc = t
		end
	elseif slam.phase == "descent" then
		slam.srvMinDown = math.min(slam.srvMinDown, vy)
		local pr = Logic.probe(s.root.Position, Logic.formRadius(s.form, P), api.rayParams, P.SlamLandProbe)
		if pr and pr.normal.Y >= math.cos(math.rad(P.MaxWalkSlopeDeg)) and math.abs(pr.clearance) <= P.GroundProbeExtra and vy > P.SlamDescentSpeed * 0.5 then
			H.resolve(api, s, pr.position, "server")
		elseif t - slam.tDesc > P.SlamDescentTimeout then
			H.abort(api, s, "timeout")
		end
	end
end

function H.onDespawn(api, s, _ability, reason: string)
	H.abort(api, s, reason)
end

return H
